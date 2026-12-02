#!/bin/bash
set -u
SRC=/root/kb/6.6; DST=/tmp/src66dev
rm -rf "$DST"
echo "== copying source (excluding build artifacts)"
rsync -a --exclude="*.o" --exclude="*.ko" --exclude="*.cmd" --exclude="vmlinux*" --exclude=".tmp_*" --exclude="Module.symvers" --exclude=".config*" --exclude="include/config" --exclude="include/generated" --exclude="usr/include" "$SRC"/ "$DST"/
echo "== size: $(du -sh $DST | cut -f1)"
zcat /mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/config-device-15u.gz > "$DST/.config"
MAKE="make -C $DST ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu-"
$MAKE olddefconfig > /tmp/src66dev-def.log 2>&1; echo "olddefconfig rc=$?"; tail -2 /tmp/src66dev-def.log
echo "release=$(cat $DST/include/config/kernel.release 2>/dev/null)"
$MAKE prepare > /tmp/src66dev-prep.log 2>&1; echo "prepare rc=$?"; grep -m3 "error:" /tmp/src66dev-prep.log || true
$MAKE modules_prepare > /tmp/src66dev-mprep.log 2>&1; echo "modules_prepare rc=$?"
echo "release=$(cat $DST/include/config/kernel.release 2>/dev/null)"
