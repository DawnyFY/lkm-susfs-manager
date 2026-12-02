#!/bin/bash
# 重编 5.x 四个 KMI（clang 18 在旧内核头文件上的 -Werror 已放宽，sus_path 的死边界已修）。
set -uo pipefail
REPO=/mnt/d/aimod/ksu-audit/release-repo; OUT=/root/kb/base/out
build() {
  KMI=$1; KDIR=$2; D="$OUT/$KMI"; mkdir -p "$D"
  echo "=== $KMI"
  ( cd "$REPO" && TOOLCHAIN=clang JOBS=12 bash tools/qemu/build_fork.sh "$KMI" "$KDIR" "$D" > "$D/build.log" 2>&1 )
  KO="$D/susfs_guard_lkm-$KMI.ko"
  if [ -s "$KO" ]; then echo "  OK $(stat -c%s "$KO") bytes"
  else echo "  FAILED"; grep -m2 "error:" "$D/build.log"; fi
}
build android12-5.10 /root/kb/trees/f-android12-5.10
build android13-5.10 /root/kb/trees/f-android13-5.10
build android13-5.15 /root/kb/trees/f-android13-5.15
build android14-5.15 /root/kb/trees/f-android14-5.15
