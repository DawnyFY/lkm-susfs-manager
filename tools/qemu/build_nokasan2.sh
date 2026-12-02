#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
T=/root/kb/6.6
OUT=/tmp/fork-nokas3
echo "config kasan: $(grep -cE "^CONFIG_KASAN=y" $T/.config)"
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- prepare > /tmp/prep66.log 2>&1; echo "prepare rc=$?"
echo "autoconf kasan: $(grep -c "^#define CONFIG_KASAN" $T/include/generated/autoconf.h 2>/dev/null)"
rm -rf "$OUT"
cd $REPO && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android15-6.6 "$T" "$OUT" > /tmp/nk3.log 2>&1; echo "build rc=$?"
K=$OUT/susfs_guard_lkm-android15-6.6.ko
if [ -f "$K" ]; then
  aarch64-linux-gnu-readelf -sW "$K" | awk '$7=="UND"{print $8}' | sort -u > /tmp/und_nk3.txt
  echo "undef=$(wc -l < /tmp/und_nk3.txt) (old=126)"
  echo "--- extra:"; comm -13 /tmp/und_old.txt /tmp/und_nk3.txt
  ls -l "$K"
else tail -6 /tmp/nk3.log; fi
