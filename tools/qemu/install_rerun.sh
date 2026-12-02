#!/bin/bash
set -u
D=/mnt/d/aimod/ksu-audit/release-repo/module/lib/fork
cp -f /tmp/fork-ship/*.ko "$D"/
ls -l "$D"/*.ko | awk '{print $5, $9}'
echo "=== 启动 QEMU 复跑（base + BL）"
REPO=/mnt/d/aimod/ksu-audit/release-repo; LOADER=/root/kb/qemu-fix/loader; BC=/root/kb/6.6/tools/bootconfig/bootconfig
declare -A T=(
 [android12-5.10]=/root/kb/trees/x-android12-5.10
 [android13-5.10]=/root/kb/trees/x-android13-5.10
 [android13-5.15]=/root/kb/trees/x-android13-5.15
 [android14-5.15]=/root/kb/trees/x-android14-5.15
 [android14-6.1]=/root/kb/trees/f-android14-6.1
 [android15-6.6]=/root/kb/6.6
 [android16-6.12]=/root/kb/trees/x-android16-6.12
 [android17-6.18]=/root/kb/trees/x-android17-6.18)
R=/tmp/qemu-rerun; mkdir -p "$R"
for K in android12-5.10 android13-5.10 android13-5.15 android14-5.15 android14-6.1 android15-6.6 android16-6.12 android17-6.18; do
  KO=$D/susfs_guard_lkm-$K.ko
  KDIR=${T[$K]} MODULE_KO=$KO LOADER=$LOADER TIMEOUT=220 bash $REPO/tools/qemu/run.sh > "$R/base-$K.log" 2>&1
  b=$(grep -ac "^QEMU_TEST PASS " "$R/base-$K.log"); bf=$(grep -ac "^QEMU_TEST FAIL " "$R/base-$K.log")
  KDIR=${T[$K]} MODULE_KO=$KO LOADER=$LOADER BOOTCONFIG_TOOL=$BC TIMEOUT=220 bash $REPO/tools/qemu/bl/run.sh > "$R/bl-$K.log" 2>&1
  l=$(grep -ac "^QEMU_TEST PASS " "$R/bl-$K.log"); lf=$(grep -ac "^QEMU_TEST FAIL " "$R/bl-$K.log")
  printf "  %-18s base=%s/%s  bl=%s/%s\n" "$K" "$b" "$bf" "$l" "$lf"
done
