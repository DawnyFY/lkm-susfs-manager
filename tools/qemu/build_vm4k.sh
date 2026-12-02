#!/bin/bash
set -u
T=/root/kb/6.6
REPO=/mnt/d/aimod/ksu-audit/release-repo
cp -f "$T/.config" /tmp/cfg66.keep
sed -i 's|^CONFIG_LOCALVERSION=.*|CONFIG_LOCALVERSION="-4k"|' "$T/.config"
grep -m1 "^CONFIG_LOCALVERSION=" "$T/.config"
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/dev/null 2>&1
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- prepare >/dev/null 2>&1
echo "release=$(cat $T/include/config/kernel.release 2>/dev/null)"
cd $REPO && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android15-6.6 "$T" /tmp/fork-vm4k > /tmp/vm4k.log 2>&1; echo "build rc=$?"
K=/tmp/fork-vm4k/susfs_guard_lkm-android15-6.6.ko
if [ -f "$K" ]; then
  aarch64-linux-gnu-readelf -p .modinfo "$K" | grep vermagic
  aarch64-linux-gnu-readelf -sW "$K" | awk '$7=="UND"{print $8}' | sort -u > /tmp/und_vm.txt
  echo "undef=$(wc -l < /tmp/und_vm.txt)  extra vs old: $(comm -13 /tmp/und_old.txt /tmp/und_vm.txt | wc -l)"
else tail -5 /tmp/vm4k.log; fi
cp -f /tmp/cfg66.keep "$T/.config"
