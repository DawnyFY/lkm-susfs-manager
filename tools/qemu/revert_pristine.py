import pathlib, re, shutil, sys

src = pathlib.Path("/tmp/pristine-kernel")
b = (src/"bl_hide.c").read_text()

# 1) drop the device-tree block entirely
i = b.find("/* /proc/device-tree is a symlink")
j = b.find("static const struct kretprobe bl_cmdline_template")
assert i > 0 and j > i, "anchors not found"
b = b[:i] + b[j:]

# 2) drop the registration / unregistration / status additions
b = re.sub(r"\n        /\* Optional: a kernel without memory_read_from_buffer.*?pr_info\("susfs_guard_lkm: BL device-tree view unavailable on this kernel\\n"\);\n", "\n", b, flags=re.S)
b = b.replace("        if (bl_dt_ok) { unregister_kretprobe(&bl_mrb); bl_dt_ok = false; }\n", "")
b = b.replace('"enabled=%d cmdline=%d bootconfig=%d devicetree=%d missed_cmdline=%d missed_bootconfig=%d\\n"',
              '"enabled=%d cmdline=%d bootconfig=%d missed_cmdline=%d missed_bootconfig=%d\\n"')
b = b.replace("bl_active, bl_active, bl_active && IS_ENABLED(CONFIG_BOOT_CONFIG), bl_dt_ok,",
              "bl_active, bl_active, bl_active && IS_ENABLED(CONFIG_BOOT_CONFIG),")
(src/"bl_hide.c").write_text(b)

m = (src/"susfs_main.c").read_text()
m = m.replace('#include "spoof_prop.h"\n', "")
m = m.replace("    SUSFS_L_SPOOF_PROP,\n", "")
m = m.replace('    /* Not a proc view: rewrites the property areas, which no proc hook can reach. */\n    { "spoof_prop", susfs_spoof_prop_init, susfs_spoof_prop_exit, false, -1 },\n', "")
m = m.replace("    { SUSFS_L_SPOOF_PROP, false },\n", "")
(src/"susfs_main.c").write_text(m)

f = (src/"Makefile").read_text()
f = re.sub(r"\n# 属性区重写层[^\n]*\n# [^\n]*\nsusfs_guard_lkm-objs \+= spoof_prop\.o\n", "\n", f)
f = f.replace("susfs_guard_lkm-objs += spoof_prop.o\n", "")
(src/"Makefile").write_text(f)

print("devicetree left:", "devicetree" in b)
print("dt block left   :", "bl_mrb" in b)
print("layer left      :", "SUSFS_L_SPOOF_PROP" in m)
print("obj left        :", "spoof_prop.o" in f)
