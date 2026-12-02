#!/bin/bash
set -u
SRC=/tmp/src-android16-6.12; O=/tmp/gkibuild-android16-6.12
[ -d "$SRC" ] || { echo "no local copy"; exit 1; }
echo "== try generating the syscall header explicitly"
make -C "$SRC" O="$O" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- arch/arm64/include/generated/uapi/asm/unistd_64.h > /tmp/gen_unistd.log 2>&1
echo "rc=$?"
tail -6 /tmp/gen_unistd.log
ls -l "$O/arch/arm64/include/generated/uapi/asm/unistd_64.h" 2>&1 | head -2
