#!/bin/bash
set -u
SRC=/tmp/fork-133-build
DST=/mnt/d/aimod/ksu-audit/release-repo/module/lib
cp -f "$SRC/susfs_guard_lkm-5.10-android12.ko" "$DST/susfs_guard_lkm-android12-5.10.ko"
cp -f "$SRC/susfs_guard_lkm-android13-5.10.ko" "$DST/susfs_guard_lkm-android13-5.10.ko"
cp -f "$SRC/susfs_guard_lkm-android13-5.15.ko" "$DST/susfs_guard_lkm-android13-5.15.ko"
cp -f "$SRC/susfs_guard_lkm-android14-5.15.ko" "$DST/susfs_guard_lkm-android14-5.15.ko"
cp -f "$SRC/susfs_guard_lkm-android14-6.1.ko"  "$DST/susfs_guard_lkm-android14-6.1.ko"
cp -f "$SRC/susfs_guard_lkm-6.6.ko"            "$DST/susfs_guard_lkm-android15-6.6.ko"
ls -l "$DST"/*.ko
