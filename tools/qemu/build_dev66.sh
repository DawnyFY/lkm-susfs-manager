#!/bin/bash
set -u
SRC=/root/kb/6.6; O=/tmp/gkidev-6677
rm -rf "$O"; mkdir -p "$O"
zcat /mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/config-device-15u.gz > "$O/.config"
MAKE="make -C $SRC O=$O ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu-"
$MAKE olddefconfig > "$O/def.log" 2>&1; echo "olddefconfig rc=$?"
echo "release=$(cat $O/include/config/kernel.release 2>/dev/null)"
$MAKE prepare > "$O/prep.log" 2>&1; echo "prepare rc=$?"; grep -m3 "error:" "$O/prep.log" || true
$MAKE modules_prepare > "$O/mprep.log" 2>&1; echo "modules_prepare rc=$?"
echo "release=$(cat $O/include/config/kernel.release 2>/dev/null)"
cd /mnt/d/aimod/ksu-audit/release-repo
TOOLCHAIN=clang JOBS=8 OUT=/tmp/fork-dev66 bash -c 'true' 2>/dev/null || true
TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android15-6.6 "$O" /tmp/fork-dev66 > /tmp/fork-dev66.log 2>&1
echo "build rc=$?"
ls -l /tmp/fork-dev66/susfs_guard_lkm-android15-6.6.ko 2>/dev/null || tail -8 /tmp/fork-dev66.log
