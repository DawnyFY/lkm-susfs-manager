#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
BOOTCONFIG_TOOL=/root/kb/6.6/tools/bootconfig/bootconfig
LOADER=/root/kb/qemu-fix/loader
declare -A T=(
 [android12-5.10]=/root/kb/trees/x-android12-5.10
 [android13-5.10]=/root/kb/trees/x-android13-5.10
 [android13-5.15]=/root/kb/trees/x-android13-5.15
 [android14-5.15]=/root/kb/trees/x-android14-5.15
 [android14-6.1]=/root/kb/trees/f-android14-6.1
 [android15-6.6]=/root/kb/6.6
 [android16-6.12]=/root/kb/trees/x-android16-6.12
 [android17-6.18]=/root/kb/trees/x-android17-6.18)
OUT=/tmp/qemu-bl-matrix-20261201; mkdir -p "$OUT"
for K in android12-5.10 android13-5.10 android13-5.15 android14-5.15 android14-6.1 android15-6.6 android16-6.12 android17-6.18; do
  KO=$REPO/module/lib/fork/susfs_guard_lkm-$K.ko
  KDIR=${T[$K]} MODULE_KO=$KO LOADER=$LOADER BOOTCONFIG_TOOL=$BOOTCONFIG_TOOL TIMEOUT=220 \
    bash $REPO/tools/qemu/bl/run.sh > "$OUT/$K.log" 2>&1
  printf "%-18s %2s pass / %s fail | %s\n" "$K" "$(grep -ac "^QEMU_TEST PASS " $OUT/$K.log)" "$(grep -ac "^QEMU_TEST FAIL " $OUT/$K.log)" "$(grep -a "PASS:\|FAIL:" $OUT/$K.log | tail -1)"
done
