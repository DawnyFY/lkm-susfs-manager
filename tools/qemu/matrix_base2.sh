#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
LOADER=/root/kb/qemu-fix/loader
OUT=/tmp/qemu-matrix-20261201
declare -A T=(
 [android14-6.1]=/root/kb/trees/f-android14-6.1
 [android15-6.6]=/root/kb/6.6
 [android16-6.12]=/root/kb/trees/x-android16-6.12
 [android17-6.18]=/root/kb/trees/x-android17-6.18)
for K in android14-6.1 android15-6.6 android16-6.12 android17-6.18; do
  echo "=== $K"
  KDIR=${T[$K]} MODULE_KO=$REPO/module/lib/fork/susfs_guard_lkm-$K.ko LOADER=$LOADER TIMEOUT=200 \
    bash $REPO/tools/qemu/run.sh > "$OUT/$K.log" 2>&1
  printf "  %s pass / %s fail | %s\n" "$(grep -ac "^QEMU_TEST PASS " $OUT/$K.log)" "$(grep -ac "^QEMU_TEST FAIL " $OUT/$K.log)" "$(grep -a "RESULT=" $OUT/$K.log | tail -1)"
done
