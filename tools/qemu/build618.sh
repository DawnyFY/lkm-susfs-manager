#!/bin/bash
set -u
SRC=/mnt/d/kernel-src/android17-6.18-src; O=/tmp/gkibuild-android17-6.18
MAKE="make -C $SRC O=$O ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu-"
rm -f "$O/arch/arm64/include/generated/uapi/asm/unistd_64.h"
$MAKE archprepare > "$O/archprep.log" 2>&1; echo "archprepare rc=$?"
F="$O/arch/arm64/include/generated/uapi/asm/unistd_64.h"
echo "unistd_64.h: $([ -f "$F" ] && echo "$(wc -c < $F) bytes / $(grep -c __NR_ $F) syscalls" || echo missing)"
$MAKE prepare > "$O/prep.log" 2>&1; echo "prepare rc=$?"; grep -m2 "error:" "$O/prep.log" || true
$MAKE modules_prepare > "$O/mprep.log" 2>&1; echo "modules_prepare rc=$?"
cd /mnt/d/aimod/ksu-audit/release-repo && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android17-6.18 "$O" /tmp/fork-133-build 2>&1 | tail -4
ls -l /tmp/fork-133-build/susfs_guard_lkm-android17-6.18.ko 2>/dev/null || echo "NO ARTIFACT"
