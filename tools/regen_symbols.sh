#!/bin/bash
# 按 module/lib/fork/ 的实际产物重新生成 lib/symbols/<kmi>.symbols。
# 清单用于加载前的本机 kallsyms 预检：必须是产物真实的未定义符号集合，
# 多一条会误报"缺符号"，少一条会漏检。
set -uo pipefail
REPO=/mnt/d/aimod/ksu-audit/release-repo
LIB="$REPO/module/lib/fork"
SYM="$REPO/module/lib/symbols"
tmp=$(mktemp -d /tmp/symregen.XXXXXX)
for k in android12-5.10 android13-5.10 android13-5.15 android14-5.15 android14-6.1 android15-6.6 android16-6.12 android17-6.18; do
  ko="$LIB/susfs_guard_lkm-$k.ko"
  [ -s "$ko" ] || { echo "MISSING $ko"; continue; }
  aarch64-linux-gnu-nm -u "$ko" | awk '{print $2}' | sed 's/@.*//' | grep -v '^$' | sort -u > "$tmp/$k.new"
  n_new=$(wc -l < "$tmp/$k.new")
  n_old=$(grep -cvE '^[[:space:]]*(#|$)' "$SYM/$k.symbols" 2>/dev/null || echo 0)
  add=$(comm -13 <(sort -u "$SYM/$k.symbols" 2>/dev/null) "$tmp/$k.new" | wc -l)
  del=$(comm -23 <(sort -u "$SYM/$k.symbols" 2>/dev/null) "$tmp/$k.new" | wc -l)
  printf "%-16s old=%-4s new=%-4s +%s -%s\n" "$k" "$n_old" "$n_new" "$add" "$del"
  cp -f "$tmp/$k.new" "$SYM/$k.symbols"
done
rm -rf "$tmp"
echo "=== 校验：清单与产物应零漂移"
rc=0
for k in android12-5.10 android13-5.10 android13-5.15 android14-5.15 android14-6.1 android15-6.6 android16-6.12 android17-6.18; do
  ko="$LIB/susfs_guard_lkm-$k.ko"
  aarch64-linux-gnu-nm -u "$ko" | awk '{print $2}' | sed 's/@.*//' | sort -u > /tmp/v.und
  sort -u "$SYM/$k.symbols" > /tmp/v.lst
  d1=$(comm -23 /tmp/v.und /tmp/v.lst | wc -l); d2=$(comm -13 /tmp/v.und /tmp/v.lst | wc -l)
  printf "%-16s 缺=%s 多=%s\n" "$k" "$d1" "$d2"
  [ "$d1" = "0" ] && [ "$d2" = "0" ] || rc=1
done
exit $rc
