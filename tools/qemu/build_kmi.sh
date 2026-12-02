#!/bin/bash
set -u
KMI=$1; SRC=$2; OUTROOT=${3:-/tmp/fork-133-build}
O=/tmp/gkibuild-$KMI
mkdir -p $O
if [ ! -f $O/.config ]; then
  make -C "$SRC" O=$O ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- gki_defconfig > $O/defconfig.log 2>&1 || { echo "defconfig failed"; tail -5 $O/defconfig.log; exit 1; }
fi
if [ ! -f $O/include/generated/autoconf.h ]; then
  make -C "$SRC" O=$O ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules_prepare > $O/prepare.log 2>&1 || { echo "prepare failed"; tail -8 $O/prepare.log; exit 1; }
fi
cd /mnt/d/aimod/ksu-audit/release-repo
TOOLCHAIN=gcc JOBS=8 bash tools/qemu/build_fork.sh "$KMI" "$O" "$OUTROOT" 2>&1 | tail -6
ls -l "$OUTROOT"/susfs_guard_lkm-$KMI.ko 2>/dev/null || echo "NO ARTIFACT $KMI"
