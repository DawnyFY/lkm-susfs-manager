#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
LOADER=/root/kb/qemu-fix/loader
declare -A TREES=(
 [android12-5.10]=/root/kb/trees/x-android12-5.10
 [android13-5.10]=/root/kb/trees/x-android13-5.10
 [android13-5.15]=/root/kb/trees/x-android13-5.15
 [android14-5.15]=/root/kb/trees/x-android14-5.15
 [android14-6.1]=/root/kb/trees/f-android14-6.1
 [android15-6.6]=/root/kb/6.6
 [android16-6.12]=/root/kb/trees/x-android16-6.12
 [android17-6.18]=/root/kb/trees/x-android17-6.18
)
OUT=/tmp/qemu-matrix-20261201; mkdir -p "$OUT"
for K in "${!TREES[@]}"; do
  KO=$REPO/module/lib/fork/susfs_guard_lkm-$K.ko
  echo "=== $K"
  KDIR=${TREES[$K]} MODULE_KO=$KO LOADER=$LOADER TIMEOUT=200 \
    bash $REPO/tools/qemu/run.sh > "$OUT/$K.log" 2>&1
  v=$(grep -aE "^QEMU_TEST (RESULT=|FAIL )" "$OUT/$K.log" | tail -2 | tr "\n" " ")
  n=$(grep -ac "^QEMU_TEST PASS " "$OUT/$K.log")
  echo "  passes=$n  $v"
done
echo "=== summary"
grep -h "passes=" "$OUT"/../qemu-matrix-20261201/*.log 2>/dev/null | head -0
for f in "$OUT"/*.log; do printf "%-22s %s\n" "$(basename $f .log)" "$(grep -ac "^QEMU_TEST PASS " $f) pass / $(grep -ac "^QEMU_TEST FAIL " $f) fail"; done
