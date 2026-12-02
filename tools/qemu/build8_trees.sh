#!/bin/bash
# 用 ext4 上已完成的就地构建（三件套齐全）产出 8 份模块。
# 每份记录：产物大小、sha256、KDIR 的 kernelrelease、config 哈希。
set -uo pipefail
REPO=/mnt/d/aimod/ksu-audit/release-repo
OUT=/root/kb/base/out
mkdir -p "$OUT"
build() {
  KMI=$1; KDIR=$2
  D="$OUT/$KMI"; mkdir -p "$D"
  echo "=== $KMI  ($KDIR)"
  ( cd "$REPO" && TOOLCHAIN=clang JOBS=12 bash tools/qemu/build_fork.sh "$KMI" "$KDIR" "$D" > "$D/build.log" 2>&1 )
  KO="$D/susfs_guard_lkm-$KMI.ko"
  if [ ! -s "$KO" ]; then echo "  FAILED"; grep -m3 "error:" "$D/build.log"; return 1; fi
  {
    echo "kmi=$KMI"; echo "kdir=$KDIR"
    echo "kernelrelease=$(make -s -C "$KDIR" ARCH=arm64 kernelrelease 2>/dev/null)"
    echo "config_sha256=$(sha256sum "$KDIR/.config" | cut -d' ' -f1)"
    echo "module_sha256=$(sha256sum "$KO" | cut -d' ' -f1)"
    echo "module_size=$(stat -c%s "$KO")"
    echo "clang=$(clang --version | head -1)"
  } > "$D/PROVENANCE.txt"
  printf "  OK %s bytes  sha=%s\n" "$(stat -c%s "$KO")" "$(sha256sum "$KO" | cut -c1-12)"
}
build android12-5.10 /root/kb/trees/f-android12-5.10
build android13-5.10 /root/kb/trees/f-android13-5.10
build android13-5.15 /root/kb/trees/f-android13-5.15
build android14-5.15 /root/kb/trees/f-android14-5.15
build android14-6.1  /root/kb/trees/f-android14-6.1
build android15-6.6  /root/kb/6.6
build android16-6.12 /root/kb/trees/x-android16-6.12
build android17-6.18 /root/kb/trees/x-android17-6.18
echo "=== summary"
ls -l "$OUT"/*/*.ko 2>/dev/null | awk '{printf "%9d %s\n", $5, $9}'
