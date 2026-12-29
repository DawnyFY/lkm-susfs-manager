// SPDX-License-Identifier: GPL-3.0-only
import java.io.*;
import java.lang.reflect.*;
import java.util.*;

public class AppListHelper2 {
    private static final char[] B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".toCharArray();

    private static String b64(byte[] data) {
        StringBuilder sb = new StringBuilder((data.length + 2) / 3 * 4);
        int i = 0;
        while (i + 2 < data.length) {
            int n = ((data[i] & 0xff) << 16) | ((data[i + 1] & 0xff) << 8) | (data[i + 2] & 0xff);
            sb.append(B64[(n >> 18) & 63]).append(B64[(n >> 12) & 63]).append(B64[(n >> 6) & 63]).append(B64[n & 63]);
            i += 3;
        }
        if (i < data.length) {
            int n = (data[i] & 0xff) << 16;
            if (i + 1 < data.length) n |= (data[i + 1] & 0xff) << 8;
            sb.append(B64[(n >> 18) & 63]).append(B64[(n >> 12) & 63]);
            sb.append(i + 1 < data.length ? B64[(n >> 6) & 63] : '=').append('=');
        }
        return sb.toString();
    }

    private static String b64str(String s) {
        try { return b64(s.getBytes("UTF-8")); } catch (Throwable t) { return ""; }
    }

    private static Set<String> pmListFlag(String flag) {
        Set<String> set = new HashSet<String>();
        try {
            Process p = new ProcessBuilder("/system/bin/pm", "list", "packages", flag).redirectErrorStream(true).start();
            BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()));
            String l;
            while ((l = r.readLine()) != null) {
                l = l.trim();
                if (l.startsWith("package:")) set.add(l.substring(8).trim());
            }
            p.waitFor();
        } catch (Throwable ignored) {}
        return set;
    }

    private static boolean isSystemPkg(String pkg, Set<String> sysPkgs, Set<String> userPkgs) {
        if (!sysPkgs.isEmpty()) return sysPkgs.contains(pkg);
        if (!userPkgs.isEmpty()) return !userPkgs.contains(pkg);
        return false;
    }

    public static void main(String[] args) {
        boolean namesOnly = false;
        boolean iconsMode = false;
        Set<String> targetPkgs = new HashSet<String>();
        if (args != null && args.length > 0) {
            if ("--names".equals(args[0])) {
                namesOnly = true;
            } else if ("--icons".equals(args[0])) {
                iconsMode = true;
                for (int i = 1; i < args.length; i++) {
                    String p = args[i] == null ? "" : args[i].trim();
                    if (!p.isEmpty()) targetPkgs.add(p);
                }
                if (targetPkgs.isEmpty()) return;
            }
        }
        try {
            Class<?> amCls = Class.forName("android.content.res.AssetManager");
            Constructor<?> amCtor = amCls.getConstructor();
            Method addAssetPath = amCls.getMethod("addAssetPath", String.class);
            Method openParser = null;
            try { openParser = amCls.getMethod("openXmlResourceParser", String.class); } catch (Throwable ignored) {}
            Method amClose = null;
            try { amClose = amCls.getMethod("close"); } catch (Throwable ignored) {}
            Class<?> dmCls = Class.forName("android.util.DisplayMetrics");
            Object dm = dmCls.getConstructor().newInstance();
            // Resources density must be non-zero; otherwise AdaptiveIconDrawable's
            // BitmapDrawable foreground scales to nothing (blank / background-only icons).
            dmCls.getField("density").setFloat(dm, 1.0f);
            dmCls.getField("densityDpi").setInt(dm, 160);
            dmCls.getField("scaledDensity").setFloat(dm, 1.0f);
            dmCls.getField("xdpi").setFloat(dm, 160f);
            dmCls.getField("ydpi").setFloat(dm, 160f);
            Class<?> cfgCls = Class.forName("android.content.res.Configuration");
            Object cfg = cfgCls.getConstructor().newInstance();
            Class<?> resCls = Class.forName("android.content.res.Resources");
            Constructor<?> resCtor = resCls.getConstructor(amCls, dmCls, cfgCls);
            Method getText = resCls.getMethod("getText", int.class);
            Method getDrawable = null;
            try { getDrawable = resCls.getMethod("getDrawable", int.class); } catch (Throwable ignored) {}
            Class<?> bitmapCls = Class.forName("android.graphics.Bitmap");
            Class<?> configCls = Class.forName("android.graphics.Bitmap$Config");
            Object argb = configCls.getField("ARGB_8888").get(null);
            Method createBitmap = bitmapCls.getMethod("createBitmap", int.class, int.class, configCls);
            Method recycleBitmap = null;
            try { recycleBitmap = bitmapCls.getMethod("recycle"); } catch (Throwable ignored) {}
            Class<?> canvasCls = Class.forName("android.graphics.Canvas");
            Constructor<?> canvasCtor = canvasCls.getConstructor(bitmapCls);
            Class<?> drawableCls = Class.forName("android.graphics.drawable.Drawable");
            Method setBounds = drawableCls.getMethod("setBounds", int.class, int.class, int.class, int.class);
            Method draw = drawableCls.getMethod("draw", canvasCls);
            Class<?> cfCls = Class.forName("android.graphics.Bitmap$CompressFormat");
            Object pngFmt = cfCls.getField("PNG").get(null);
            Object iconFmt = pngFmt;
            String iconPrefix = "";
            int iconQuality = 100;
            if (iconsMode) {
                try {
                    iconFmt = cfCls.getField("WEBP").get(null);
                    iconPrefix = "webp:";
                    iconQuality = 80;
                } catch (Throwable ignored) {}
            }
            Method compress = bitmapCls.getMethod("compress", cfCls, int.class, OutputStream.class);

            Process proc = new ProcessBuilder("/system/bin/pm", "list", "packages", "-f").redirectErrorStream(true).start();
            BufferedReader br = new BufferedReader(new InputStreamReader(proc.getInputStream()));
            List<String> pkgs = new ArrayList<String>();
            List<String> apks = new ArrayList<String>();
            String line;
            while ((line = br.readLine()) != null) {
                if (!line.startsWith("package:")) continue;
                String rest = line.substring(8);
                int eq = rest.lastIndexOf('=');
                if (eq <= 0) continue;
                String pkgName = rest.substring(eq + 1).trim();
                if (iconsMode && !targetPkgs.contains(pkgName)) continue;
                apks.add(rest.substring(0, eq));
                pkgs.add(pkgName);
            }
            proc.waitFor();
            Set<String> systemPkgs = iconsMode ? Collections.<String>emptySet() : pmListFlag("-s");
            Set<String> userPkgs = (iconsMode || !systemPkgs.isEmpty()) ? Collections.<String>emptySet() : pmListFlag("-3");
            List<String> outLines = new ArrayList<String>();
            List<String> sortKeys = new ArrayList<String>();
            for (int i = 0; i < pkgs.size(); i++) {
                String pkg = pkgs.get(i);
                String apk = apks.get(i);
                String label = pkg;
                String iconB64 = "";
                Object am = null;
                try {
                    am = amCtor.newInstance();
                    Object cookie = addAssetPath.invoke(am, apk);
                    Object res = resCtor.newInstance(am, dm, cfg);
                    Object parser = null;
                    if (openParser != null) parser = openParser.invoke(am, "AndroidManifest.xml");
                    else {
                        Method op2 = amCls.getMethod("openXmlResourceParser", int.class, String.class);
                        parser = op2.invoke(am, ((Integer) cookie).intValue(), "AndroidManifest.xml");
                    }
                    Class<?> pCls = parser.getClass();
                    Method next = pCls.getMethod("next");
                    Method getEventType = pCls.getMethod("getEventType");
                    Method getName = pCls.getMethod("getName");
                    Method getAttrCount = pCls.getMethod("getAttributeCount");
                    Method getNameRes = pCls.getMethod("getAttributeNameResource", int.class);
                    Method getResVal = pCls.getMethod("getAttributeResourceValue", int.class, int.class);
                    Method getVal = pCls.getMethod("getAttributeValue", int.class);
                    int labelRes = 0, iconRes = 0, firstIconRes = 0, roundIconRes = 0;
                    String rawLabel = null;
                    while (true) {
                        int ev = ((Integer) getEventType.invoke(parser)).intValue();
                        if (ev == 1) break;
                        if (ev == 2) {
                            boolean isApp = "application".equals(getName.invoke(parser));
                            int n = ((Integer) getAttrCount.invoke(parser)).intValue();
                            for (int a = 0; a < n; a++) {
                                int nr = ((Integer) getNameRes.invoke(parser, a)).intValue();
                                if (nr == 0x01010001 && isApp && labelRes == 0 && rawLabel == null) {
                                    String raw = (String) getVal.invoke(parser, a);
                                    if (raw != null && !raw.startsWith("@")) rawLabel = raw;
                                    int rv = ((Integer) getResVal.invoke(parser, a, 0)).intValue();
                                    if (rv != 0) labelRes = rv;
                                } else if (!namesOnly && nr == 0x01010002) {
                                    int rv = ((Integer) getResVal.invoke(parser, a, 0)).intValue();
                                    if (rv != 0) {
                                        if (isApp && iconRes == 0) iconRes = rv;
                                        if (firstIconRes == 0) firstIconRes = rv;
                                    }
                                } else if (!namesOnly && nr == 0x0101052d) {
                                    int rv = ((Integer) getResVal.invoke(parser, a, 0)).intValue();
                                    if (rv != 0) roundIconRes = rv;
                                }
                            }
                        }
                        next.invoke(parser);
                    }
                    if (iconRes == 0) iconRes = roundIconRes != 0 ? roundIconRes : firstIconRes;
                    if (rawLabel != null && !rawLabel.isEmpty()) label = rawLabel;
                    else if (labelRes != 0) {
                        try {
                            Object t = getText.invoke(res, labelRes);
                            if (t != null) label = t.toString();
                        } catch (Throwable ignored) {}
                    }
                    if (!namesOnly && iconRes != 0 && getDrawable != null) {
                        Object bmp = null;
                        try {
                            Object d = getDrawable.invoke(res, iconRes);
                            if (d != null) {
                                bmp = createBitmap.invoke(null, 72, 72, argb);
                                Object canvas = canvasCtor.newInstance(bmp);
                                setBounds.invoke(d, 0, 0, 72, 72);
                                draw.invoke(d, canvas);
                                ByteArrayOutputStream bos = new ByteArrayOutputStream();
                                compress.invoke(bmp, iconFmt, iconQuality, bos);
                                byte[] bytes = bos.toByteArray();
                                if (bytes.length > 0) iconB64 = iconPrefix + b64(bytes);
                            }
                        } catch (Throwable ignored) {
                        } finally {
                            if (bmp != null && recycleBitmap != null) {
                                try { recycleBitmap.invoke(bmp); } catch (Throwable ignored) {}
                            }
                        }
                    }
                } catch (Throwable t) {
                    if (i == 0) {
                        System.err.println("first app error: " + t);
                        if (t.getCause() != null) t.getCause().printStackTrace(System.err);
                    }
                } finally {
                    if (am != null && amClose != null) {
                        try { amClose.invoke(am); } catch (Throwable ignored) {}
                    }
                }
                String sysFlag = iconsMode ? "0" : (isSystemPkg(pkg, systemPkgs, userPkgs) ? "1" : "0");
                outLines.add(b64str(pkg) + "\t" + b64str(label) + "\t" + iconB64 + "\t" + sysFlag);
                sortKeys.add(label.toLowerCase(Locale.ROOT) + "\u0000" + pkg);
            }
            Integer[] idx = new Integer[outLines.size()];
            for (int i = 0; i < idx.length; i++) idx[i] = i;
            final List<String> sk = sortKeys;
            Arrays.sort(idx, new Comparator<Integer>() {
                public int compare(Integer a, Integer b) { return sk.get(a).compareTo(sk.get(b)); }
            });
            PrintStream out = new PrintStream(new BufferedOutputStream(System.out), false, "UTF-8");
            for (int i : idx) out.println(outLines.get(i));
            out.flush();
        } catch (Throwable t) {
            t.printStackTrace(System.err);
            System.exit(1);
        }
    }
}
