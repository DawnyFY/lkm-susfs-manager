#!/bin/bash
A=/mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66.ko
B=/tmp/fork-lazy66/susfs_guard_lkm-android15-6.6.ko
for f in "$A" "$B"; do
  echo "=== $(basename $f)"
  aarch64-linux-gnu-readelf -sW "$f" | grep -E "__kcfi_typeid_" | awk '{print $2, $8}' | sort -k2 | head -6
  echo "  kcfi typeid count: $(aarch64-linux-gnu-readelf -sW "$f" | grep -c __kcfi_typeid_)"
  echo "  .text size: $(aarch64-linux-gnu-readelf -SW "$f" | awk '$2==".text"{print $6}')"
done
echo "=== 类型哈希集合差异（按符号名比对取值）"
aarch64-linux-gnu-readelf -sW "$A" | grep __kcfi_typeid_ | awk '{print $8, $2}' | sort > /tmp/kcfi_old.txt
aarch64-linux-gnu-readelf -sW "$B" | grep __kcfi_typeid_ | awk '{print $8, $2}' | sort > /tmp/kcfi_new.txt
echo "相同的行数: $(comm -12 /tmp/kcfi_old.txt /tmp/kcfi_new.txt | wc -l)"
echo "仅旧有: $(comm -23 /tmp/kcfi_old.txt /tmp/kcfi_new.txt | wc -l)  仅新有: $(comm -13 /tmp/kcfi_old.txt /tmp/kcfi_new.txt | wc -l)"
