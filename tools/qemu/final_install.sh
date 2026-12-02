#!/bin/bash
set -u
SRC=/tmp/fork-133-build; DST=/mnt/d/aimod/ksu-audit/release-repo/module/lib/fork
cp -f "$SRC/susfs_guard_lkm-android16-6.12.ko" "$DST/susfs_guard_lkm-android16-6.12.ko"
cp -f "$SRC/susfs_guard_lkm-android17-6.18.ko" "$DST/susfs_guard_lkm-android17-6.18.ko"
echo "=== 8 个 KMI"
for f in "$DST"/*.ko; do printf "%-46s %8s  syms=%s\n" "$(basename $f)" "$(stat -c%s $f)" "$(aarch64-linux-gnu-readelf -sW $f | grep -cE "spoof_prop|prop_spoof|bl_mrb")"; done
