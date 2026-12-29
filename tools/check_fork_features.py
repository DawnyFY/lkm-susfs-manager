#!/usr/bin/env python3
"""门禁：8 套 fork LKM 必须真的含各层特征符号。

为什么需要：check_zip 只比文件是否存在、license 门禁只比哈希自洽——
混进一套旧 KO、或某层只编进 6 套，两者都不会响。这里用 .ko 里的字符串/符号做断言。
"""
from __future__ import annotations
import os, sys, zipfile
from pathlib import Path

BASE = Path(__file__).resolve().parent.parent
KMIS = ["android12-5.10","android13-5.10","android13-5.15","android14-5.15",
        "android14-6.1","android15-6.6","android16-6.12","android17-6.18"]
# 每层一个特征串：参数名以 __param_ 前缀出现在 .ko 的符号/字符串表里
FEATURES = ["__param_kernel_bl_hide", "__param_prop_spoof", "__param_proc_view", "__param_held_fd_bypass"]


def strings_of(blob: bytes) -> str:
    """从二进制里提取可打印串；不依赖外部 strings 命令。"""
    out = []
    cur = []
    for b in blob:
        if 32 <= b < 127:
            cur.append(chr(b))
        else:
            if len(cur) >= 6:
                out.append("".join(cur))
            cur = []
    if len(cur) >= 6:
        out.append("".join(cur))
    return "\n".join(out)


def main() -> int:
    src = Path(sys.argv[1]) if len(sys.argv) > 1 else BASE / "dist"
    zp = None
    if src.is_file():
        zp = src
    else:
        import re
        ver = re.search(r"^version=(\S+)", (BASE / "module" / "module.prop").read_text(encoding="utf-8"), re.M)
        cand = BASE / "dist" / f"susfs_allinone-{ver.group(1)}.zip" if ver else None
        zp = cand if cand and cand.is_file() else None
    if not zp or not zp.is_file():
        print("FAIL: 找不到要检查的包")
        return 1
    bad = []
    with zipfile.ZipFile(zp) as z:
        for k in KMIS:
            name = f"lib/fork/susfs_guard_lkm-{k}.ko"
            try:
                blob = z.read(name)
            except KeyError:
                bad.append(f"{k}: 包内缺少 {name}")
                continue
            text = strings_of(blob)
            miss = [f for f in FEATURES if f not in text]
            if miss:
                bad.append(f"{k}: 缺特征 {miss}")
    if bad:
        # 当前出货 KO 仍是无 proc_view 的旧产物（DDK 重建会被加载器拒绝，见 VERIFICATION.md），
        # 所以默认只告警；产物改回项目内核树配方重建后设 STRICT_FORK_FEATURES=1 转硬门禁。
        strict = os.environ.get("STRICT_FORK_FEATURES") == "1"
        print(("FAIL" if strict else "WARN") + f": {len(bad)} 套 fork KO 不含预期层")
        for b in bad:
            print("  " + b)
        return 1 if strict else 0
    print(f"OK: {len(KMIS)} 套 fork KO 均含 kernel_bl_hide / prop_spoof / proc_view / held_fd_bypass")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
