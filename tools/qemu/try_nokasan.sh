#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
cd $REPO
KCFLAGS="-fno-sanitize=kernel-address" TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android15-6.6 /root/kb/6.6 /tmp/fork-nokasan > /tmp/nokasan.log 2>&1
echo "rc=$?"
K=/tmp/fork-nokasan/susfs_guard_lkm-android15-6.6.ko
if [ -f "$K" ]; then
  ls -l "$K"
  aarch64-linux-gnu-readelf -sW "$K" | awk '$7=="UND"{print $8}' | sort -u > /tmp/und_nk.txt
  echo "count=$(wc -l < /tmp/und_nk.txt) (old=126)"
  echo "--- extra vs old:"; comm -13 /tmp/und_old.txt /tmp/und_nk.txt
else tail -6 /tmp/nokasan.log; fi
