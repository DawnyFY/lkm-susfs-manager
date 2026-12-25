#!/usr/bin/env python3
"""Validate the packaged SUSFS 管理器 ZIP.

Usage:
    python tools/check_zip.py [path/to/module.zip]

Checks archive integrity, required files, module name/version, branch
support strings, WebUI fields, and executable modes.
"""
from __future__ import annotations

import hashlib
import re
import sys
import zipfile
from pathlib import Path

BASE = Path(__file__).resolve().parent.parent

# 与 build_module_zip / check_release_notes 共用同一份 manifest 规则
import os as _os_, sys as _sys_
_sys_.path.insert(0, str(Path(__file__).resolve().parent))
from manifest_rule import manifest_skip  # noqa: E402
def _version_key(p: Path):
    import re
    m = re.search(r"susfs_allinone-(\d+(?:\.\d+)*)", p.name)
    return tuple(int(x) for x in m.group(1).split(".")) if m else (0,)

def _newest_zip() -> Path:
    """默认目标：module.prop 当前版本对应的精确包名。

    以前按版本号元组取最大 —— 本地 dist 里残留 1.3.4-dev.zip 时，
    「无参数 check_zip」校验的根本不是当前发布候选（1.3.3），门禁形同虚设。
    """
    import re as _re
    prop = BASE / "module" / "module.prop"
    try:
        ver = _re.search(r"^version=(\S+)", prop.read_text(encoding="utf-8"), _re.M).group(1)
    except Exception:
        ver = ""
    if ver:
        exact = BASE / "dist" / f"susfs_allinone-{ver}.zip"
        if exact.is_file():
            return exact
    # 没有精确包时**不要**静默退回「版本号最大」的包：那会让门禁去校验一个
    # 根本不是当前发布候选的文件（实测会选到残留的 1.3.4-dev.zip）。
    return BASE / "dist" / f"susfs_allinone-{ver or 'MISSING'}.zip"

DEFAULT = _newest_zip()

REQUIRED = {
    "module.prop",
    "common.sh",
    "load.sh",
    "apply.sh",
    "ctl.sh",
    "action.sh",
    "customize.sh",
    "post-fs-data.sh",
    "boot-completed.sh",
    "webroot/index.html",
    "webroot/assets/app.js",
    "webroot/assets/app.css",
    "config/sus_path_loop.txt",
    "pid_guard.sh",
    "pid_guard_ctl.sh",
    "config/pid_guard.conf",
    "lib/pid_guard/android12-5.10/generic_pid_guard.ko",
    "lib/pid_guard/android13-5.10/generic_pid_guard.ko",
    "lib/pid_guard/android13-5.15/generic_pid_guard.ko",
    "lib/pid_guard/android14-5.15/generic_pid_guard.ko",
    "lib/pid_guard/android14-6.1/generic_pid_guard.ko",
    "lib/pid_guard/android15-6.6/generic_pid_guard.ko",
    "lib/pid_guard/android16-6.12/generic_pid_guard.ko",
    "lib/pid_guard/android17-6.18/generic_pid_guard.ko",

    "service.sh",
    "kmi.sh",
    "kmis",
    "uninstall.sh",
    "config/config.ini.default",
    "bin/susfs_insmod",
    "bin/ksu_susfs_good",
    "provenance.json",
    "lib/fork/susfs_guard_lkm-android12-5.10.ko",
    "lib/susfs_guard_lkm-android12-5.10.ko",
    "lib/fork/susfs_guard_lkm-android13-5.10.ko",
    "lib/susfs_guard_lkm-android13-5.10.ko",
    "lib/fork/susfs_guard_lkm-android13-5.15.ko",
    "lib/susfs_guard_lkm-android13-5.15.ko",
    "lib/fork/susfs_guard_lkm-android14-5.15.ko",
    "lib/susfs_guard_lkm-android14-5.15.ko",
    "lib/fork/susfs_guard_lkm-android14-6.1.ko",
    "lib/susfs_guard_lkm-android14-6.1.ko",
    "lib/fork/susfs_guard_lkm-android15-6.6.ko",
    "lib/susfs_guard_lkm-android15-6.6.ko",
    "lib/fork/susfs_guard_lkm-android16-6.12.ko",
    "lib/susfs_guard_lkm-android16-6.12.ko",
    "lib/fork/susfs_guard_lkm-android17-6.18.ko",
    "lib/susfs_guard_lkm-android17-6.18.ko",
}
EXEC_REQUIRED = {"load.sh", "apply.sh", "ctl.sh", "action.sh", "customize.sh", "service.sh",
                 "pid_guard.sh", "pid_guard_ctl.sh",
                 "boot-completed.sh", "post-fs-data.sh", "uninstall.sh"}


def _webui_fingerprint() -> str:
    """调用统一的指纹实现（tools/webui_fingerprint.py），保证与 build_webui.sh 一致。"""
    import importlib.util
    import os

    here = os.path.dirname(os.path.abspath(__file__))
    target = os.path.join(here, "webui_fingerprint.py")
    if not os.path.isfile(target):
        return ""
    spec = importlib.util.spec_from_file_location("webui_fingerprint", target)
    if spec is None or spec.loader is None:
        return ""
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.fingerprint(os.path.join(os.path.dirname(here), "webui"))

def _js_syntax_check(source: str) -> None:
    """用 node --check 校验 app.js 语法；无 node 时明确 SKIP（不算通过）。"""
    import shutil, subprocess, tempfile, os
    node = shutil.which("node")
    if not node:
        # WSL 里没有 node，但可以直接借 Windows 的 node.exe——出包的推荐环境正是 WSL，
        # 以前这里打印 SKIP 却仍被门禁计为通过，语法坏掉的 bundle 照样能发出去。
        for cand in ("/mnt/c/Program Files/nodejs/node.exe", "/mnt/c/Program Files/nodejs/node"):
            if os.path.isfile(cand):
                node = cand
                break
    if not node:
        if os.environ.get("ALLOW_JS_SKIP") == "1":
            print("SKIP: 没有 node，按 ALLOW_JS_SKIP=1 显式跳过 JS 语法检查")
            return
        fail("没有可用的 node，无法校验 webroot/assets/app.js 语法"
             "（安装 node，或用 ALLOW_JS_SKIP=1 显式承担风险）")
    fd, path = tempfile.mkstemp(suffix=".js")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(source)
        # 借 Windows 的 node.exe 时它读不了 WSL 路径，必须换成盘符形式
        target = path
        if node.lower().endswith(".exe") and os.name != "nt":
            # 只有在 WSL 里借 Windows 的 node.exe 时才需要转换；
            # 原生 Windows / git-bash 本来就传 Windows 路径，强走 wslpath 会直接失败
            # （git-bash 没有 wslpath，实测让所有 Windows 侧校验变红）。
            try:
                target = subprocess.run(["wslpath", "-w", path], capture_output=True,
                                        text=True, check=True).stdout.strip()
            except Exception:
                fail("在 WSL 里调用 Windows 的 node.exe 失败：缺 wslpath，无法转换路径")
        proc = subprocess.run([node, "--check", target], capture_output=True, text=True)
        if proc.returncode != 0:
            detail = (proc.stderr or proc.stdout or "").strip().splitlines()
            fail("webroot/assets/app.js syntax error: " + (detail[0] if detail else "node --check failed"))
    finally:
        try:
            os.unlink(path)
        except OSError:
            pass


def fail(message: str) -> None:
    print(f"FAIL: {message}")
    raise SystemExit(1)


def verify_manifest(z: zipfile.ZipFile, names: set[str]) -> None:
    """Validate .cache.files / .cache.meta against the actual archive bytes."""
    if ".cache.files" not in names or ".cache.meta" not in names:
        fail("missing .cache.files or .cache.meta")
    manifest = z.read(".cache.files")
    if not manifest.strip():
        fail("empty .cache.files")
    seen: dict[str, str] = {}
    for line in manifest.decode("utf-8", "replace").splitlines():
        if not line.strip():
            continue
        parts = line.split("  ", 1)
        if len(parts) != 2 or len(parts[0]) != 64:
            fail(f"bad manifest line: {line[:80]}")
        digest, name = parts[0].lower(), parts[1]
        if name in seen:
            fail(f"duplicate manifest entry: {name}")
        if name not in names:
            fail(f"manifest entry missing from zip: {name}")
        actual = hashlib.sha256(z.read(name)).hexdigest()
        if actual != digest:
            fail(f"manifest hash mismatch: {name}")
        seen[name] = digest
    meta_text = z.read(".cache.meta").decode("utf-8", "replace")
    meta = {}
    for line in meta_text.splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            meta[k.strip()] = v.strip()
    if meta.get("manifest_sha256", "").lower() != hashlib.sha256(manifest).hexdigest():
        fail(".cache.meta manifest_sha256 mismatch")
    try:
        if int(meta.get("files", "-1")) != len(seen):
            fail(".cache.meta files count mismatch")
    except ValueError:
        fail(".cache.meta files is not an integer")
    # 规则统一来自 tools/manifest_rule.py（此前这里内联复制过一份，改规则时会静默漂移）
    extra = [n for n in names if n not in seen and not manifest_skip(n)]
    if extra:
        fail(f"unmanifested zip entries: {', '.join(sorted(extra)[:5])}")
    print(f"manifest: {len(seen)} files verified")
def main() -> int:
    path = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT
    if not path.is_file():
        fail(f"missing {path}")
    # 运行期密钥/状态绝不能进入发布包
    with zipfile.ZipFile(path) as _z:
        _names = set(_z.namelist())
    if any(n.startswith("state/") or "install_key" in n for n in _names):
        fail("release zip contains state/ or install_key")

    raw = path.read_bytes()
    digest = hashlib.sha256(raw).hexdigest().upper()
    print(f"file: {path}")
    print(f"size: {len(raw)}")
    print(f"sha256: {digest}")

    with zipfile.ZipFile(path) as z:
        bad = z.testzip()
        if bad is not None:
            fail(f"corrupt entry: {bad}")
        names = set(z.namelist())
        missing = sorted(REQUIRED - names)
        if missing:
            fail(f"missing entries: {', '.join(missing)}")

        prop = z.read("module.prop").decode("utf-8")
        if "name=LKM SUSFS管理器" not in prop:
            fail("module.prop name is not LKM SUSFS管理器")
        _src = BASE / "module" / "module.prop"
        if not _src.is_file():
            _src = BASE / "module.prop"
        _expect_v = re.search(r"^version=(.+)$", _src.read_text(encoding="utf-8"), re.M)
        _expect_c = re.search(r"^versionCode=(.+)$", _src.read_text(encoding="utf-8"), re.M)
        if _expect_v and f"version={_expect_v.group(1).strip()}" not in prop:
            fail("module.prop version mismatch vs repo module.prop")
        if _expect_c and f"versionCode={_expect_c.group(1).strip()}" not in prop:
            fail("module.prop versionCode mismatch vs repo module.prop")

        common = z.read("common.sh").decode("utf-8")
        for token in ("find_susfs_bin", "select_susfs_bin", "ksu_branch", "marker_exists"):
            if token not in common:
                fail(f"common.sh missing {token}")

        customize = z.read("customize.sh").decode("utf-8")
        for token in ("SukiSU", "ReSukiSU", "KernelSU Next"):
            if token not in customize:
                fail(f"customize.sh missing branch token {token}")

        html = z.read("webroot/index.html").decode("utf-8")
        for token in ("<title>LKM SUSFS管理器</title>", "assets/app.js", "assets/app.css"):
            if token not in html:
                fail(f"webroot/index.html missing {token}")
        # WebUI 必须相对路径加载资源：ksu:// 与 file:// 下绝对路径会 404
        if 'src="/' in html or 'href="/' in html:
            fail("webroot/index.html uses absolute asset paths")

        app = z.read("webroot/assets/app.js").decode("utf-8")
        for token in ("ctl.sh", "root_manager", "pid_guard_reload", "set_stats"):
            if token not in app:
                fail(f"webroot/assets/app.js missing {token}")
        for token in ("/data/adb/modules/susfs_allinone/ctl.sh",):
            if token not in app:
                fail(f"webroot/assets/app.js missing control path {token}")

        # 真的做一次 JS 语法检查。以前只查字符串 token：把 app.js 追加一行
        # "this is not valid js(((" 之后，token 全在，门禁照样 OK —— 一个语法坏掉的
        # bundle 能一路发出去。node --check 是最省事且可信的判据；
        # 没有 node 的环境（如 WSL）明确报 SKIP，不假装通过。
        _js_syntax_check(app)

        for name in sorted(EXEC_REQUIRED):
            mode = (z.getinfo(name).external_attr >> 16) & 0o777
            if mode != 0o755:
                fail(f"{name} mode is {oct(mode)}, expected 0o755")
        common_mode = (z.getinfo("common.sh").external_attr >> 16) & 0o777
        if common_mode != 0o644:
            fail(f"common.sh mode is {oct(common_mode)}, expected 0o644")

        # WebUI 产物必须与源码一致：改 webui/src 后忘了 rebuild，这里会拦下来
        if "webroot/.build.json" not in names:
            fail("missing webroot/.build.json (run tools/build_webui.sh)")
        import json as _json
        stamp = _json.loads(z.read("webroot/.build.json").decode("utf-8"))
        want = stamp.get("source_sha256") or ""
        proc = _webui_fingerprint()
        if not want:
            fail("webroot/.build.json missing source_sha256")
        if proc != want:
            fail("webroot is stale: source_sha256 mismatch (rerun tools/build_webui.sh)")

        verify_manifest(z, names)

    print("OK: archive, manifest, branch support, WebUI and modes validated")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
