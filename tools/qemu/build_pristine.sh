#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
T=/root/kb/6.6
K=$REPO/source/upstream-lkm/kernel
rm -rf /tmp/pristine-kernel; cp -a "$K" /tmp/pristine-kernel
python3 $REPO/tools/qemu/revert_pristine.py
cp -f "$T/.config" /tmp/cfg66.pristine
sed -i 's|^CONFIG_LOCALVERSION=.*|CONFIG_LOCALVERSION="-4k"|' "$T/.config"
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/dev/null 2>&1
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- prepare >/dev/null 2>&1
echo "release=$(cat $T/include/config/kernel.release)"
mv "$K" /tmp/kernel.full
cp -a /tmp/pristine-kernel "$K"
cd $REPO && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android15-6.6 "$T" /tmp/fork-pristine > /tmp/pristine.log 2>&1; echo "build rc=$?"
rm -rf "$K"; mv /tmp/kernel.full "$K"
ls -l /tmp/fork-pristine/*.ko 2>/dev/null || tail -5 /tmp/pristine.log
cp -f /tmp/cfg66.pristine "$T/.config"
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- prepare >/dev/null 2>&1
