#!/usr/bin/env python3
"""Build the SUSFS 管理器 module ZIP from ./module.

Usage:
    python tools/build_module_zip.py

The output is dist/susfs_allinone-<version>.zip. The script assigns
executable modes to shell entrypoints and the bundled binaries, matching
the original packaging, and normalizes stray CR bytes in text payloads
(a CR in a #!/bin/sh script makes MODDIR end with CR and breaks every
"$MODDIR/..." lookup on device).
"""
from __future__ import annotations

import hashlib
import os
import re
import sys
import zipfile
from pathlib import Path

BASE = Path(__file__).resolve().parent.parent
# Support both layouts:
#   handoff:  <base>/module/module.prop
#   git repo: <base>/module.prop
SRC = BASE / "module"
if not (SRC / "module.prop").is_file() and (BASE / "module.prop").is_file():
    SRC = BASE
DIST = BASE / "dist"

EXEC_NAMES = {
    "action.sh",
    "load.sh",
    "apply.sh",
    "ctl.sh",
    "post-fs-data.sh",
    "boot-completed.sh",
    "service.sh",
    "pid_guard.sh",
    "uninstall.sh",
    "pid_guard_ctl.sh",
    "customize.sh",
    "bin/susfs_insmod",
    "bin/ksu_susfs_good",
}
TEXT_SUFFIXES = (".sh", ".prop", ".json", ".txt", ".md", ".js", ".css", ".html", ".default", ".ini", ".conf")
MANIFEST_NAME = ".cache.files"
BUILD_INFO_NAME = ".cache.meta"
# manifest 覆盖「随包发布的文件」，但必须排除两类：
#   1) 缓存自身与其他安装期产物（customize.sh 安装后不在模块目录里）；
#   2) **运行期会被合法修改**的文件：config/config.ini、规则 *.txt、pid_guard.conf。
# 真机教训：把 config/ 整个塞进 manifest 后，用户一改配置就被完整性守卫判成
# "17 个文件与发布包不一致 → 拒绝应用规则"，apply 直接停摆。
# 同时保留初版修复的意图：config.ini.default 这类「随包默认值」必须进 manifest，
# 否则改默认值可以完全不留痕。
# module.prop 的 description 是**模块运行时自己改写**的（apply.sh 的 set_description
# 会写「✅ 运行中 | N 条规则 …」），纳入完整性校验后必然判成 modified。
# 它与 config.ini 同属「运行期会变」的文件，进 manifest 就会把正常状态报成篡改。
MANIFEST_SKIP_PREFIXES = ("state/",)
MANIFEST_SKIP_FILES = {".cache.files", ".cache.meta", "customize.sh", "module.prop"}


def manifest_skip(rel: str) -> bool:
    if rel in MANIFEST_SKIP_FILES or rel.startswith(MANIFEST_SKIP_PREFIXES):
        return True
    # config/ 下只有随包发布的 *.default 参与完整性校验
    if rel.startswith("config/") and not rel.endswith(".default"):
        return True
    return False
SKIP_DIRS = {
    "state", "__pycache__", ".git", ".github",
    "tools", "docs", "dist", "conversation", "device_snapshot",
    "preview", "research", "legacy", "handoff", "github",
}
SKIP_FILES = {
    "README.md", "README.en.md", "START_HERE.md", "RELEASE_NOTES.md", ".gitignore",
    "CHANGELOG.md", "CONTRIBUTING.md", "SECURITY.md", "CODE_OF_CONDUCT.md",
    "ISSUE_TEMPLATE", "PULL_REQUEST_TEMPLATE.md",
}


def module_version() -> str:
    prop = SRC / "module.prop"
    text = prop.read_text(encoding="utf-8")
    match = re.search(r"^version=(.+)$", text, re.MULTILINE)
    return match.group(1).strip() if match else "unknown"


LEGAL_FILES = ("LICENSE", "LICENSE-GPL-2.0", "LICENSE-AGPL-3.0", "NOTICE", "provenance.json")


def collect_files():
    """收集要打包的文件（rel -> bytes），跳过开发文件。"""
    items = {}
    for root, dirs, files in os.walk(SRC):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for name in sorted(files):
            full = Path(root) / name
            rel = full.relative_to(SRC).as_posix()
            if rel in SKIP_FILES or rel.endswith((".log", ".tmp")):
                continue
            if rel.startswith("RELEASE_NOTES") or rel.startswith("CHANGELOG"):
                continue
            data = full.read_bytes()
            if rel.endswith(TEXT_SUFFIXES) and b"\r" in data:
                print(f"WARN: CR bytes in {rel}; normalizing to LF", file=sys.stderr)
                data = data.replace(b"\r\n", b"\n").replace(b"\r", b"\n")
            items[rel] = data
    # 法律/来源文件保留在仓库根目录，打包时注入 zip 根目录
    for name in LEGAL_FILES:
        src = BASE / name
        if src.is_file() and name not in items:
            items[name] = src.read_bytes()
    return items


def main() -> int:
    if not (SRC / "module.prop").is_file():
        print(f"missing module source: {SRC}", file=sys.stderr)
        return 1
    DIST.mkdir(parents=True, exist_ok=True)
    out = DIST / f"susfs_allinone-{module_version()}.zip"

    items = collect_files()


    manifest_lines = []
    for rel in sorted(items):
        if manifest_skip(rel):
            continue
        manifest_lines.append(f"{hashlib.sha256(items[rel]).hexdigest()}  {rel}")
    manifest = ("\n".join(manifest_lines) + "\n").encode("utf-8")
    manifest_hash = hashlib.sha256(manifest).hexdigest()
    items[MANIFEST_NAME] = manifest
    items[BUILD_INFO_NAME] = (
        f"version={module_version()}\n"
        f"manifest_sha256={manifest_hash}\n"
        f"files={len(manifest_lines)}\n"
    ).encode("utf-8")

    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for rel in sorted(items):
            # Fixed timestamps keep the ZIP byte-reproducible across machines.
            info = zipfile.ZipInfo(rel, date_time=(1980, 1, 1, 0, 0, 0))
            info.external_attr = ((0o755 if rel in EXEC_NAMES else 0o644) & 0xFFFF) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, items[rel])

    zip_hash = hashlib.sha256(out.read_bytes()).hexdigest()
    print(f"wrote {out} ({out.stat().st_size} bytes)")
    print(f"sha256: {zip_hash}")
    print(f"manifest: {len(manifest_lines)} files, sha256={manifest_hash}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())