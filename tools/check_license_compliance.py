#!/usr/bin/env python3
"""License-compliance gate for a built module zip.

usage: python check_license_compliance.py [dist/susfs_allinone-*.zip ...]
Exit 0 = all checks pass; 1 = gaps found (each printed as GAP:).
"""
from __future__ import annotations

import hashlib
import json
import re
import stat
import sys
from collections import Counter
import zipfile
from pathlib import Path


def sha(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest().upper()


def _version_key(p: Path):
    """Sort susfs_allinone-X.Y.Z[.dev] numerically, not lexicographically."""
    m = re.search(r"susfs_allinone-(\d+(?:\.\d+)*)", p.name)
    return tuple(int(x) for x in m.group(1).split(".")) if m else (0,)


def _canonical(name: str) -> bool:
    return bool(name) and not any(c in name for c in "\\:\x00") and all(
        part not in ("", ".", "..") for part in name.split("/")
    )


def _asset_path(name: str) -> str | None:
    """Packaging keeps module-relative paths; only two legacy aliases exist."""
    if not _canonical(name) or any(c in name for c in "*?[]<>"):
        return None
    if "/" not in name:
        if name.endswith(".ko"):
            name = "lib/" + name
        elif name == "susfs_insmod":
            name = "bin/" + name
    if re.fullmatch(r"lib/(?:fork/)?[^/]+\.ko", name):
        return name
    if re.fullmatch(r"lib/pid_guard/[^/]+/generic_pid_guard\.ko", name):
        return name
    if re.fullmatch(r"bin/[^/]+", name):
        return name
    return None


def _registry(z: zipfile.ZipFile, names: set[str], gaps: list[str]) -> None:
    def pairs(items):
        result = {}
        for key, value in items:
            if key in result:
                gaps.append(f"provenance 重复 JSON 键: {key}")
            result[key] = value
        return result

    try:
        raw = z.read("provenance.json").decode("utf-8") if "provenance.json" in names else ""
        prov = json.loads(raw, object_pairs_hook=pairs)
    except (UnicodeError, ValueError, RecursionError) as exc:
        gaps.append(f"provenance.json 缺失或格式错误: {exc}")
        return
    if not isinstance(prov, dict):
        gaps.append("provenance.json 顶层须为对象")
        return
    if not isinstance(prov.get("license"), str) or not prov["license"].strip():
        gaps.append("provenance.json 未标注许可证")

    registry: dict[str, str] = {}

    def declare(name, digest, origin, seen):
        target = _asset_path(name) if isinstance(name, str) else None
        if target is None:
            gaps.append(f"{origin} 非规范资产路径: {name!r}")
            return
        if target in seen:
            gaps.append(f"{origin} 重复/别名声明: {target}")
        seen.add(target)
        if not isinstance(digest, str) or re.fullmatch(r"[0-9a-fA-F]{64}", digest) is None:
            gaps.append(f"{origin} 无效 SHA256: {target}")
            return
        digest = digest.upper()
        if target in registry and registry[target] != digest:
            gaps.append(f"{target} provenance 声明哈希冲突 ({origin})")
        registry[target] = digest
        if target not in names:
            gaps.append(f"provenance 列出的 {target} 不在包内")
        elif sha(z.read(target)) != digest:
            gaps.append(f"{target} 与 provenance 哈希不一致 ({origin})")

    def asset_map(value, origin):
        if not isinstance(value, dict):
            gaps.append(f"{origin} 须为 SHA256 对象")
            return
        seen: set[str] = set()
        for name, digest in value.items():
            declare(name, digest, origin, seen)

    top = prov.get("assets_sha256")
    asset_map(top, "assets_sha256")
    components = prov.get("components", [])
    if not isinstance(components, list):
        gaps.append("components 须为数组")
        components = []
    expected_files: set[str] = set()
    for i, component in enumerate(components):
        origin = f"components[{i}]"
        if not isinstance(component, dict):
            gaps.append(f"{origin} 须为对象")
            continue
        files = component.get("files", [])
        valid_files = isinstance(files, list) and all(isinstance(f, str) for f in files)
        if not valid_files:
            gaps.append(f"{origin}.files 须为字符串数组")
        if valid_files:
            if len(files) != len(set(files)):
                gaps.append(f"{origin}.files 重复声明")
            for name in files:
                if not _canonical(name):
                    gaps.append(f"{origin}.files 非规范路径: {name!r}")
                elif not any(c in name for c in "*?[]<>"):
                    if _asset_path(name) != name:
                        gaps.append(f"{origin}.files 非规范资产路径: {name!r}")
                    else:
                        expected_files.add(name)
        if "assets_sha256" in component:
            asset_map(component["assets_sha256"], origin + ".assets_sha256")
        if "sha256" in component:
            # A scalar digest belongs to exactly one explicit canonical file,
            # never to a glob, a free-text mention, or another component's file.
            if not valid_files or len(files) != 1 or not _canonical(files[0]) or _asset_path(files[0]) != files[0]:
                gaps.append(f"{origin}.sha256 须绑定唯一规范 files 路径")
            else:
                declare(files[0], component["sha256"], origin + ".sha256", set())

    for name in sorted(expected_files):
        if name not in names:
            gaps.append(f"components.files 列出的 {name} 不在包内")
        if name not in registry:
            gaps.append(f"components.files 缺少资产哈希: {name}")

    binaries = set()
    for name in sorted(names):
        with z.open(name) as member:
            magic = member.read(4)
        if name.endswith(".ko") or magic == b"\x7fELF" or name in {"bin/susfs_insmod", "bin/ksu_susfs_good"}:
            binaries.add(name)
            if _asset_path(name) != name:
                gaps.append(f"二进制位置非规范: {name}")
            if name not in registry:
                gaps.append(f"未登记二进制: {name}")
    if binaries and not top:
        gaps.append("包内含二进制但顶层 assets_sha256 缺失或为空")


def _check_zip(z: zipfile.ZipFile) -> list[str]:
    gaps: list[str] = []
    infos = z.infolist()
    counts = Counter(info.filename for info in infos)
    for name, count in counts.items():
        if count != 1:
            gaps.append(f"重复 ZIP member: {name}")
    for info in infos:
        name = info.filename[:-1] if info.is_dir() else info.filename
        if not _canonical(name) or info.orig_filename != info.filename:
            gaps.append(f"非规范 ZIP 路径: {info.orig_filename!r}")
        mode = stat.S_IFMT(info.external_attr >> 16)
        if mode not in (0, stat.S_IFREG, stat.S_IFDIR):
            gaps.append(f"非普通 ZIP member: {info.filename}")
    names = {info.filename for info in infos if not info.is_dir()}
    for info in infos:
        parts = info.filename.rstrip("/").split("/")
        if any("/".join(parts[:i]) in names for i in range(1, len(parts))) or (info.is_dir() and info.filename[:-1] in names):
            gaps.append(f"ZIP 文件/目录冲突: {info.filename}")

    def need(cond: bool, msg: str) -> None:
        if not cond:
            gaps.append(msg)

    need("LICENSE" in names, "缺少 LICENSE（GPL-3.0 全文）")
    lic = z.read("LICENSE").decode("utf-8", "replace") if "LICENSE" in names else ""
    need("GNU GENERAL PUBLIC LICENSE" in lic and "Version 3" in lic, "LICENSE 不是 GPLv3 全文")
    need("LICENSE-GPL-2.0" in names, "缺少 LICENSE-GPL-2.0 全文（内核模块与上游 .ko 用）")
    g2 = z.read("LICENSE-GPL-2.0").decode("utf-8", "replace") if "LICENSE-GPL-2.0" in names else ""
    need("Version 2" in g2, "LICENSE-GPL-2.0 不是 GPLv2 全文")
    notice = z.read("NOTICE").decode("utf-8", "replace") if "NOTICE" in names else ""
    need("GPL-3.0-only" in notice, "NOTICE 未声明自有代码为 GPL-3.0-only")
    need("分层许可" in notice or "layered" in notice.lower(), "NOTICE 未说明分层许可关系")
    need("LICENSE-AGPL-3.0" in names, "缺少 AGPL-3.0 全文（bundled ksu_susfs 为 sidex15/ksu_module_susfs, AGPL-3.0）")
    need("NOTICE" in names or "THIRD_PARTY.md" in names, "缺少 NOTICE/THIRD_PARTY 第三方声明")

    _registry(z, names, gaps)

    prop = z.read("module.prop").decode("utf-8", "replace") if "module.prop" in names else ""
    need("inforcqb" in prop, "module.prop 未署名 LKM 作者 inforcqb")
    need("sidex15" in prop or "simonpunk" in prop, "module.prop 未署名 ksu_susfs 作者 sidex15 & simonpunk (AGPL-3.0)")
    return gaps


def check(path: Path) -> list[str]:
    try:
        with zipfile.ZipFile(path) as z:
            return _check_zip(z)
    except (OSError, zipfile.BadZipFile, RuntimeError, NotImplementedError, EOFError, ValueError) as exc:
        return [f"ZIP 读取失败: {exc}"]


def main() -> int:
    args = sys.argv[1:]
    if args:
        paths = [Path(a) for a in args]
    else:
        # 不带参数时选 dist 下版本号最新的 zip，避免默认值随版本过期
        cands = sorted(Path("dist").glob("susfs_allinone-*.zip"), key=_version_key)
        if not cands:
            print("no zip found under dist/; pass a path explicitly")
            return 1
        print(f"(no path given, using latest: {cands[-1]})")
        paths = [cands[-1]]
    rc = 0
    for path in paths:
        if not path.is_file():
            print(f"{path}: MISSING")
            rc = 1
            continue
        gaps = check(path)
        print(f"zip: {path}")
        if gaps:
            rc = 1
            print(f"RESULT: {len(gaps)} GAP(S)")
            for g in gaps:
                print(" GAP:", g)
        else:
            print("RESULT: OK")
    return rc


if __name__ == "__main__":
    raise SystemExit(main())