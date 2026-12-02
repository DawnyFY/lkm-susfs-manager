#!/bin/bash
set -u
cd /mnt/d/aimod/ksu-audit/release-repo
echo "=== restore official lib/*.ko"
git checkout -- module/lib/*.ko && echo restored
echo "=== install fork builds into lib/fork"
SRC=/tmp/fork-133-build; DST=module/lib/fork
cp -f "$SRC/susfs_guard_lkm-5.10-android12.ko" "$DST/susfs_guard_lkm-android12-5.10.ko"
cp -f "$SRC/susfs_guard_lkm-android13-5.10.ko" "$DST/susfs_guard_lkm-android13-5.10.ko"
cp -f "$SRC/susfs_guard_lkm-android13-5.15.ko" "$DST/susfs_guard_lkm-android13-5.15.ko"
cp -f "$SRC/susfs_guard_lkm-android14-5.15.ko" "$DST/susfs_guard_lkm-android14-5.15.ko"
cp -f "$SRC/susfs_guard_lkm-android14-6.1.ko"  "$DST/susfs_guard_lkm-android14-6.1.ko"
cp -f "$SRC/susfs_guard_lkm-6.6.ko"            "$DST/susfs_guard_lkm-android15-6.6.ko"
echo "=== sizes"
ls -l module/lib/*.ko | head -3
echo ---
ls -l module/lib/fork/*.ko
