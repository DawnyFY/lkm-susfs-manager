#!/bin/bash
A=/mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66.ko
B=/mnt/d/aimod/ksu-audit/release-repo/module/lib/fork/susfs_guard_lkm-android15-6.6.ko
for f in "$A" "$B"; do echo "=== $(basename $f)";
  echo -n "  kcfi syms: "; aarch64-linux-gnu-readelf -sW "$f" | grep -c "kcfi"
  echo -n "  .kcfi section: "; aarch64-linux-gnu-readelf -SW "$f" | grep -c "kcfi"
  echo -n "  BTF section: "; aarch64-linux-gnu-readelf -SW "$f" | grep -c "\.BTF"
  echo -n "  eh_frame: "; aarch64-linux-gnu-readelf -SW "$f" | grep -c "eh_frame"
  echo "  comment: $(aarch64-linux-gnu-readelf -p .comment $f 2>/dev/null | grep -m2 -o "clang version [0-9.]*" | tr "\n" " ")"
done
