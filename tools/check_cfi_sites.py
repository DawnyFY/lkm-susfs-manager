#!/usr/bin/env python3
"""检查包内 fork KO 的 CFI 插桩是否与目标 KMI 的 CFI 方案相符。

背景：Android GKI 从 5.10/5.15 起用 LLVM CFI，6.1 起改用 kCFI。内核在**间接调用点**
校验被调函数的类型哈希：
  - kCFI：调用点读被调函数前 4 字节类型 id，不匹配就 brk #0x8228；
  - LLVM CFI：经 __cfi_check 与 .cfi_jt 影子表。
模块若在关闭 CFI 的树上编译，函数没有类型哈希，内核一旦通过指针调用它（LSM 钩子正是
这么被调用的）就会触发 trap。console=ttynull 的机器上这表现为加载后静默复位，
上层看不到任何日志——所以必须在产物层面查，而不是相信「编译成功」。

判定边界：只说明产物里存在 CFI 插桩痕迹，不证明每个钩子函数都插桩正确。
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile

OBJDUMP = "llvm-objdump" if shutil.which("llvm-objdump") else "aarch64-linux-gnu-objdump"
READELF = "aarch64-linux-gnu-readelf"

FORK_FN_PREFIXES = (
    "spoof_prop_",
    "prop_patch_page_cache",
    "drop_page",
    "bl_",
    "pv_",
    "susfs_bl_",
    "susfs_proc_view_",
    "sus_path_caller_holds_inode",
    "susfs_uname_",
)

# KMI -> 期望的 CFI 方案
SCHEME = {
    "android12-5.10": "llvm-cfi",
    "android13-5.10": "llvm-cfi",
    "android13-5.15": "llvm-cfi",
    "android14-5.15": "llvm-cfi",
    "android14-6.1": "kcfi",
    "android15-6.6": "kcfi",
    "android16-6.12": "kcfi",
    "android17-6.18": "kcfi",
}


def kmi_of(path):
    name = os.path.basename(path)
    if name.startswith("susfs_guard_lkm-"):
        name = name[len("susfs_guard_lkm-"):]
    return name[:-3] if name.endswith(".ko") else name


def run(cmd):
    return subprocess.run(cmd, capture_output=True, text=True).stdout


def inspect(path):
    dis = run([OBJDUMP, "-d", "-r", path])
    kcfi_traps = dis.count("#0x8228")
    secs = run([READELF, "-SW", path])
    has_cfi_jt = ".cfi_jt" in secs
    has_cfi_check = "__cfi_check" in run([READELF, "-sW", path])
    fork_cfi_hits = []
    cur_fn = None
    for line in dis.splitlines():
        if line.endswith(">:") and " <" in line:
            cur_fn = line.split("<", 1)[1].split(">", 1)[0]
        elif cur_fn and cur_fn.startswith(FORK_FN_PREFIXES):
            if "__cfi_slowpath" in line or "#0x8228" in line:
                fork_cfi_hits.append(f"{cur_fn}: {line.strip()}")
    return kcfi_traps, has_cfi_jt, has_cfi_check, fork_cfi_hits


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("kos", nargs="*")
    ap.add_argument("--zip", help="校验发布包内的 fork KO")
    args = ap.parse_args(argv[1:])

    targets = list(args.kos)
    tmp = None
    try:
        if args.zip:
            tmp = tempfile.mkdtemp(prefix="cfi-", dir="/tmp")
            with zipfile.ZipFile(args.zip) as zf:
                for name in zf.namelist():
                    if name.startswith("lib/fork/susfs_guard_lkm-") and name.endswith(".ko"):
                        out = os.path.join(tmp, os.path.basename(name))
                        with open(out, "wb") as fh, zf.open(name) as src:
                            fh.write(src.read())
                        targets.append(out)
        if not targets:
            print("FAIL 没有要校验的 KO")
            return 1

        failures = 0
        for path in sorted(targets):
            kmi = kmi_of(path)
            want = SCHEME.get(kmi)
            if want is None:
                print("WARN %-20s 未知 KMI，跳过 CFI 检查" % kmi)
                continue
            traps, cfi_jt, cfi_check, fork_cfi_hits = inspect(path)
            if want == "kcfi":
                ok = traps > 0
                detail = "kCFI trap 序列 %d 处" % traps
            else:
                ok = cfi_jt or cfi_check
                detail = ".cfi_jt=%s __cfi_check=%s" % (cfi_jt, cfi_check)
            if fork_cfi_hits:
                ok = False
                detail += "；fork 函数含未保护 CFI 间接调用 %d 处（首个：%s）" % (
                    len(fork_cfi_hits), fork_cfi_hits[0]
                )
            if ok:
                print("OK   %-20s %-9s %s" % (kmi, want, detail))
            else:
                print("FAIL %-20s %-9s %s" % (kmi, want, detail))
                failures += 1
        if failures:
            print()
            print("结论：%d 个产物缺少与目标 KMI 相符的 CFI 插桩。" % failures)
            return 1
        print()
        print("结论：所有产物都带目标 KMI 所需的 CFI 插桩（仅证明存在插桩，不证明逐函数正确）。")
        return 0
    finally:
        if tmp:
            shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
