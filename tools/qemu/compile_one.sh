#!/bin/bash
set -u
WORK=/tmp/fork54-smoke
export PATH=/tmp/llvm11/bin:/usr/bin:/bin
for f in spoof_prop.o bl_hide.o; do
  echo "=== $f"
  make -C /tmp/gki54-cfi11 M=$WORK/kernel ARCH=arm64 LLVM=1 LLVM_IAS=1 \
    CC=/tmp/llvm11/bin/clang LD=/tmp/llvm11/bin/ld.lld HOSTCC=/usr/bin/gcc \
    CROSS_COMPILE=aarch64-linux-gnu- CLANG_TRIPLE=aarch64-linux-gnu- \
    $WORK/kernel/$f 2>&1 | grep -E 'error|warning|CC ' | head -12
done
ls -l $WORK/kernel/*.o 2>/dev/null | head -5
