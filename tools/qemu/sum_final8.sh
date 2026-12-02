#!/bin/bash
echo "=== per-KMI"
for f in /tmp/fork-final/*.ko; do [ -f "$f" ] || continue;
  k=$(basename "$f" .ko | sed "s/susfs_guard_lkm-//")
  n=$(aarch64-linux-gnu-readelf -sW "$f" | awk '$7=="UND"{print $8}' | sort -u | wc -l)
  ks=$(aarch64-linux-gnu-readelf -sW "$f" | awk '$7=="UND"{print $8}' | grep -c kasan || true)
  printf "  %-18s %8s bytes  undef=%-4s kasan=%s\n" "$k" "$(stat -c%s $f)" "$n" "$ks"
done
echo "=== 6.6 vs old KO"
K=/tmp/fork-final/susfs_guard_lkm-android15-6.6.ko
if [ -f "$K" ]; then
  aarch64-linux-gnu-readelf -sW "$K" | awk '$7=="UND"{print $8}' | sort -u > /tmp/und_fin.txt
  echo "extra:"; comm -13 /tmp/und_old.txt /tmp/und_fin.txt | sed "s/^/  + /"
  echo "missing:"; comm -23 /tmp/und_old.txt /tmp/und_fin.txt | sed "s/^/  - /"
fi
echo "=== log tail"
grep -E "FAILED|kasan now" /tmp/final8.log 2>/dev/null | head -10
