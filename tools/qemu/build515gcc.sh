#!/bin/bash
# 5.15 用 gcc：clang 18 已移除 -fconserve-stack，而 5.15 的 Makefile 无条件加它。
# 这两个 GKI 配置未开 CONFIG_CFI_CLANG，因此 gcc 产物不会缺 CFI 类型哈希。
set -uo pipefail
REPO=/mnt/d/aimod/ksu-audit/release-repo; OUT=/root/kb/base/out
build() {
  KMI=$1; KDIR=$2; D="$OUT/$KMI"; mkdir -p "$D"
  echo "=== $KMI (gcc)"
  ( cd "$REPO" && TOOLCHAIN=gcc JOBS=12 bash tools/qemu/build_fork.sh "$KMI" "$KDIR" "$D" > "$D/build.log" 2>&1 )
  KO="$D/susfs_guard_lkm-$KMI.ko"
  if [ -s "$KO" ]; then echo "  OK $(stat -c%s "$KO") bytes"
  else echo "  FAILED"; grep -m2 "error:" "$D/build.log"; fi
}
build android13-5.15 /root/kb/trees/f-android13-5.15
build android14-5.15 /root/kb/trees/f-android14-5.15
