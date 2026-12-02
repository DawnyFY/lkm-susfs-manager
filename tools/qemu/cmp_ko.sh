#!/bin/bash
A=/mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66.ko
B=/mnt/d/aimod/ksu-audit/release-repo/module/lib/fork/susfs_guard_lkm-android15-6.6.ko
for f in "$A" "$B"; do echo "=== $(basename $f) $(stat -c%s $f) bytes"; 
  aarch64-linux-gnu-readelf -p .modinfo "$f" 2>/dev/null | grep -E "vermagic|name=|depends|retpoline|intree" | head -6
  echo -n "  __versions size: "; aarch64-linux-gnu-readelf -SW "$f" 2>/dev/null | awk "/__versions/{print \$6}"
  echo -n "  cfictx/btf sections: "; aarch64-linux-gnu-readelf -SW "$f" 2>/dev/null | grep -cE "__cfi|BTF"
  echo -n "  spoof_prop syms: "; aarch64-linux-gnu-readelf -sW "$f" 2>/dev/null | grep -c spoof_prop
done
