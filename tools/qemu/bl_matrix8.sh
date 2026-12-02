#!/bin/bash
# 8 个 KMI 的 BL 隐藏断言集（34 项）矩阵。
set -uo pipefail
REPO=/mnt/d/aimod/ksu-audit/release-repo
OUT=/root/kb/base/out
LOADER=${LOADER:-/root/kb/qemu-fix/loader}
TOOL=${BOOTCONFIG_TOOL:-/root/kb/6.6/tools/bootconfig/bootconfig}
RES=/root/kb/base/qemu-matrix-bl
mkdir -p "$RES"
one() {
  KMI=$1; KDIR=$2
  KO="$OUT/$KMI/susfs_guard_lkm-$KMI.ko"
  [ -s "$KO" ] || { echo "[$KMI] missing ko"; return; }
  BOOTCONFIG_TOOL="$TOOL" KDIR="$KDIR" MODULE_KO="$KO" LOADER="$LOADER" TIMEOUT=120 \
    bash "$REPO/tools/qemu/bl/run.sh" > "$RES/$KMI.txt" 2>&1
  p=$(grep -ac "QEMU_TEST PASS" "$RES/$KMI.txt" || true)
  f=$(grep -ac "QEMU_TEST FAIL" "$RES/$KMI.txt" || true)
  printf "%-16s PASS=%-3s FAIL=%-3s\n" "$KMI" "$p" "$f"
  grep -a "QEMU_TEST FAIL" "$RES/$KMI.txt" | head -3
}
one android12-5.10  /root/kb/trees/f-android12-5.10
one android13-5.10  /root/kb/trees/f-android13-5.10
one android13-5.15  /root/kb/trees/f-android13-5.15
one android14-5.15  /root/kb/trees/f-android14-5.15
one android14-6.1   /root/kb/trees/f-android14-6.1
one android15-6.6   /root/kb/6.6
one android16-6.12  /root/kb/trees/x-android16-6.12
one android17-6.18  /root/kb/trees/x-android17-6.18
