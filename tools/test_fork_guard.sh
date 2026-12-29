#!/bin/bash
# 验证 ctl.sh fork 前置校验的判定逻辑（不碰设备）：用真实 release 串走 select_kmi + 文件存在性。
set -uo pipefail
REPO=${1:-$(cd "$(dirname "$0")/.." && pwd)}
MODDIR="$REPO"
[ -f "$REPO/module/module.prop" ] && MODDIR="$REPO/module"
[ -f "$MODDIR/kmi.sh" ] || { echo "FAIL  missing $MODDIR/kmi.sh"; exit 1; }
# shellcheck source=/dev/null
. "$MODDIR/kmi.sh"

fail=0
check() {
  rel=$1
  expect_kmi=$2
  kmi=$(select_kmi "$rel" "$MODDIR" 2>/dev/null) || kmi=""
  if [ -z "$expect_kmi" ]; then
    if [ -z "$kmi" ]; then
      echo "PASS  $rel -> 未匹配 KMI（预期拒绝）"
    else
      echo "FAIL  $rel -> 预期不匹配，实际得到 $kmi"
      fail=1
    fi
    return
  fi
  if [ "$kmi" != "$expect_kmi" ]; then
    echo "FAIL  $rel -> expect=$expect_kmi got=${kmi:-none}"
    fail=1
    return
  fi
  f="$MODDIR/lib/fork/susfs_guard_lkm-$kmi.ko"
  if [ -s "$f" ]; then
    echo "PASS  $rel -> $kmi，fork 文件存在，允许"
  else
    echo "FAIL  $rel -> $kmi，缺 $f"
    fail=1
  fi
}

check "6.6.77-android15-8-gca30f3b4bef6-abogki440974771-4k" "android15-6.6"
check "5.10.272-android12-9-00001-gdeadbeef-4k" "android12-5.10"
check "5.15.223-android13-8-00002-gcafe-4k" "android13-5.15"
check "6.1.182-android14-11-gabc-4k" "android14-6.1"
check "5.4.210-qgki-ga1b2c3d" ""
exit "$fail"
