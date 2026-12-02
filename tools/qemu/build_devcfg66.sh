#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
T=/tmp/src66dev
echo "=== 设备配置树状态"
[ -f "$T/.config" ] && echo "config ok, release=$(cat $T/include/config/kernel.release 2>/dev/null)" || { echo "重建中"; exit 1; }
echo "=== KASAN/CFI/SCS 实际值"
grep -E "^CONFIG_(KASAN|CFI_CLANG|SHADOW_CALL_STACK|LTO|LOCALVERSION)=" "$T/.config" | head -6
echo "=== 构建（设备配置）"
cd $REPO && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android15-6.6 "$T" /tmp/fork-devcfg > /tmp/devcfg.log 2>&1; echo "rc=$?"
K=/tmp/fork-devcfg/susfs_guard_lkm-android15-6.6.ko
if [ -f "$K" ]; then
  echo "size=$(stat -c%s $K)  vermagic=$(aarch64-linux-gnu-readelf -p .modinfo $K | grep -o "vermagic=[^ ]*")"
  echo "undef=$(aarch64-linux-gnu-readelf -sW $K | awk '$7=="UND"{print $8}' | sort -u | wc -l)  kasan=$(aarch64-linux-gnu-readelf -sW $K | awk '$7=="UND"{print $8}' | grep -c kasan)"
  echo "devicetree=$(strings -a $K | grep -c devicetree)  spoof_prop=$(strings -a $K | grep -c spoof_prop)"
else tail -8 /tmp/devcfg.log; fi
