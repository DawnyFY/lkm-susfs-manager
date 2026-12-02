#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
OUT=/tmp/fork-guard8
rm -rf "$OUT"; mkdir -p "$OUT"
declare -A T=(
 [android12-5.10]=/root/kb/trees/x-android12-5.10
 [android13-5.10]=/root/kb/trees/x-android13-5.10
 [android13-5.15]=/root/kb/trees/x-android13-5.15
 [android14-5.15]=/root/kb/trees/x-android14-5.15
 [android14-6.1]=/root/kb/trees/f-android14-6.1
 [android15-6.6]=/tmp/src66dev
 [android16-6.12]=/root/kb/trees/x-android16-6.12
 [android17-6.18]=/root/kb/trees/x-android17-6.18)
for K in "${!T[@]}"; do
  ( cd $REPO && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh "$K" "${T[$K]}" "$OUT" > "$OUT/log-$K.txt" 2>&1 )
  if [ -f "$OUT/susfs_guard_lkm-$K.ko" ]; then echo "  OK $K $(stat -c%s $OUT/susfs_guard_lkm-$K.ko)"; else echo "  FAILED $K"; tail -3 "$OUT/log-$K.txt"; fi
done
