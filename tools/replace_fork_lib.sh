#!/bin/bash
# 用本次修复后的 8 份产物替换 module/lib/fork/。
# 旧文件备份到仓库外（避免被打进发行包），逐份核对 sha256 与 prop_spoof 特征。
set -uo pipefail
REPO=/mnt/d/aimod/ksu-audit/release-repo
SRC=/root/kb/base/out
DST="$REPO/module/lib/fork"
BK=/root/kb/backup/fork-old-$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p "$BK"
echo "备份到 $BK"
cp -a "$DST"/. "$BK"/
echo "备份 sha256:"; sha256sum "$BK"/*.ko | sed 's/^/  /'

rc=0
for k in android12-5.10 android13-5.10 android13-5.15 android14-5.15 android14-6.1 android15-6.6 android16-6.12 android17-6.18; do
  s="$SRC/$k/susfs_guard_lkm-$k.ko"
  d="$DST/susfs_guard_lkm-$k.ko"
  if [ ! -s "$s" ]; then echo "MISSING source $k"; rc=1; continue; fi
  cp -f "$s" "$d"
  a=$(sha256sum "$s" | cut -d' ' -f1); b=$(sha256sum "$d" | cut -d' ' -f1)
  ps=$(strings "$d" | grep -c prop_spoof)
  printf "%-16s %8s bytes  sha_match=%s prop_spoof=%s\n" "$k" "$(stat -c%s "$d")" \
     "$([ "$a" = "$b" ] && echo yes || echo NO)" "$ps"
  [ "$a" = "$b" ] || rc=1
  [ "$ps" -gt 0 ] || { echo "  WARN: $k 缺 prop_spoof 特征"; rc=1; }
done
echo "=== 结果: rc=$rc"
exit $rc
