#!/bin/bash
# 校验某个树当前的 .config 是否与"该源码树 freshly generated 的 gki_defconfig"一致。
# 只在 ext4 上做（Windows 盘检出的树是残缺的，不可用）。
set -uo pipefail
TREE=${1:?tree}
TMP=$(mktemp -d /tmp/cfgcheck.XXXXXX)
if [[ "$(make -s -C "$TREE" ARCH=arm64 kernelversion)" == 5.* ]]; then
  A=(ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- CC="clang --target=aarch64-linux-gnu" LD=ld.lld)
else
  A=(ARCH=arm64 LLVM=1 LLVM_IAS=1)
fi
make -C "$TREE" O="$TMP" "${A[@]}" gki_defconfig >/dev/null 2>&1 || { echo "DEFCONFIG-FAIL $TREE"; rm -rf "$TMP"; exit 1; }
if diff -q "$TMP/.config" "$TREE/.config" >/dev/null 2>&1; then
  echo "MATCH $TREE"
else
  echo "DIFF  $TREE  ($(diff "$TMP/.config" "$TREE/.config" | grep -c '^[<>]') lines)"
fi
rm -rf "$TMP"
