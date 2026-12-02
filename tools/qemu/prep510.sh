#!/bin/bash
set -u
SRC=/mnt/d/kernel-src/android12-5.10-src
O=/tmp/gkibuild-5.10-android12
make -C "$SRC" O="$O" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules_prepare > "$O/prepare3.log" 2>&1
echo "modules_prepare rc=$?"
tail -3 "$O/prepare3.log"
ls -l "$O/scripts/module.lds" 2>&1 | head -2
cd /mnt/d/aimod/ksu-audit/release-repo
TOOLCHAIN=gcc JOBS=8 bash tools/qemu/build_fork.sh 5.10-android12 "$O" /tmp/fork-133-build 2>&1 | tail -6
ls -l /tmp/fork-133-build/susfs_guard_lkm-5.10-android12.ko 2>/dev/null || echo "NO ARTIFACT"
