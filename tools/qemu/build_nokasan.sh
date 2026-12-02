#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
OUT=/tmp/fork-nokas2
rm -rf "$OUT"
cd $REPO && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android15-6.6 /root/kb/6.6 "$OUT" > /tmp/nk2.log 2>&1
echo "rc=$?"
K=$OUT/susfs_guard_lkm-android15-6.6.ko
if [ -f "$K" ]; then
  aarch64-linux-gnu-readelf -sW "$K" | awk '$7=="UND"{print $8}' | sort -u > /tmp/und_nk2.txt
  echo "undef=$(wc -l < /tmp/und_nk2.txt) (old=126)"
  echo "--- extra vs old:"; comm -13 /tmp/und_old.txt /tmp/und_nk2.txt
  echo "--- missing vs old:"; comm -23 /tmp/und_old.txt /tmp/und_nk2.txt
  ls -l "$K"
else tail -5 /tmp/nk2.log; fi
