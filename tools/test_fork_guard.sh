#!/bin/bash
# 验证 ctl.sh fork 前置校验的判定逻辑（不碰设备）：用真实 release 串走 select_kmi + 文件存在性。
set -uo pipefail
REPO=/mnt/d/aimod/ksu-audit/release-repo
MODDIR="$REPO/module"
# shellcheck source=/dev/null
. "$MODDIR/kmi.sh"

check() {
  rel=$1
  kmi=$(select_kmi "$rel" "$MODDIR" 2>/dev/null) || kmi=""
  if [ -z "$kmi" ]; then
    echo "  $rel -> 未匹配 KMI，拒绝开启 fork"
    return
  fi
  f="$MODDIR/lib/fork/susfs_guard_lkm-$kmi.ko"
  if [ -s "$f" ]; then echo "  $rel -> $kmi，fork 文件存在，允许"
  else echo "  $rel -> $kmi，缺 $f，拒绝"; fi
}

check "6.6.77-android15-8-gca30f3b4bef6-abogki440974771-4k"
check "5.10.272-android12-9-00001-gdeadbeef-4k"
check "5.15.223-android13-8-00002-gcafe-4k"
check "6.1.182-android14-11-gabc-4k"
check "5.4.210-qgki-ga1b2c3d"
