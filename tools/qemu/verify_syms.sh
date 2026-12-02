#!/bin/bash
L=/mnt/d/aimod/ksu-audit/release-repo/module/lib
for f in susfs_guard_lkm-android12-5.10.ko susfs_guard_lkm-android14-6.1.ko susfs_guard_lkm-android15-6.6.ko; do
  echo "=== $f"
  aarch64-linux-gnu-readelf -sW "$L/$f" 2>/dev/null | grep -cE "spoof_prop|prop_spoof|bl_mrb"
  strings -a "$L/$f" | grep -cE "spoof_prop|prop_spoof.conf|androidboot.verifiedbootstate"
done
