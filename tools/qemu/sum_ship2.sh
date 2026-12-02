#!/bin/bash
for f in /tmp/fork-ship/*.ko; do
  k=$(basename "$f" .ko | sed "s/susfs_guard_lkm-//")
  n=$(aarch64-linux-gnu-readelf -sW "$f" | awk '$7=="UND"{print $8}' | sort -u | wc -l)
  ks=$(aarch64-linux-gnu-readelf -sW "$f" | awk '$7=="UND"{print $8}' | grep -c kasan)
  sp=$(aarch64-linux-gnu-readelf -sW "$f" | grep -c spoof_prop)
  printf "  %-18s %8s bytes  undef=%-4s kasan=%s  spoof=%s\n" "$k" "$(stat -c%s $f)" "$n" "$ks" "$sp"
done
echo "=== 6.6 与已知可加载版本的差异"
aarch64-linux-gnu-readelf -sW /tmp/fork-ship/susfs_guard_lkm-android15-6.6.ko | awk '$7=="UND"{print $8}' | sort -u > /tmp/und_ship.txt
echo "extra:"; comm -13 /tmp/und_old.txt /tmp/und_ship.txt | sed "s/^/  + /"
echo "missing:"; comm -23 /tmp/und_old.txt /tmp/und_ship.txt | sed "s/^/  - /"
