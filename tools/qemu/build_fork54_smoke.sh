#!/bin/bash
# Smoke build of the fork LKM against the local 5.4 tree: only to catch syntax/semantic
# errors in the newly added files.  The fork targets 5.10+, so unrelated 5.4 gaps are expected.
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
WORK=/tmp/fork54-smoke
rm -rf $WORK; mkdir -p $WORK
rsync -a "$REPO/source/upstream-lkm/kernel/" $WORK/kernel/
export PATH=/tmp/llvm11/bin:/usr/bin:/bin
make -C /tmp/gki54-cfi11 M=$WORK/kernel ARCH=arm64 LLVM=1 LLVM_IAS=1 \
  CC=/tmp/llvm11/bin/clang LD=/tmp/llvm11/bin/ld.lld HOSTCC=/usr/bin/gcc \
  CROSS_COMPILE=aarch64-linux-gnu- CLANG_TRIPLE=aarch64-linux-gnu- \
  KBUILD_MODPOST_WARN=1 -j8 modules > /tmp/fork54-smoke.log 2>&1
echo "rc=$?"
echo "=== errors mentioning our files"
grep -E '(spoof_prop|bl_hide)\.c:[0-9]+:' /tmp/fork54-smoke.log | head -20
echo "=== first 12 errors overall"
grep -E 'error:' /tmp/fork54-smoke.log | head -12
