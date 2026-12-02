#!/bin/bash
set -u
T=/tmp/gki66
REPO=/mnt/d/aimod/ksu-audit/release-repo
"$T/scripts/config" --file "$T/.config" -d DEBUG_INFO_BTF -d DEBUG_INFO_BTF_MODULES >/dev/null 2>&1
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/dev/null 2>&1
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- prepare >/dev/null 2>&1
echo "release=$(cat $T/include/config/kernel.release)"
echo "btf_on=$(grep -c "^CONFIG_DEBUG_INFO_BTF=y" "$T/.config")"
cd $REPO
TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android15-6.6 "$T" /tmp/fork-gki66 > /tmp/gki66-build2.log 2>&1
echo "build_rc=$?"
K=/tmp/fork-gki66/susfs_guard_lkm-android15-6.6.ko
if [ -f "$K" ]; then
  echo "size=$(stat -c%s "$K")"
  echo "undef=$(aarch64-linux-gnu-readelf -sW "$K" | awk '$7=="UND"{print $8}' | sort -u | wc -l)"
  cp -f "$K" /mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/gki66.ko && echo copied
else tail -5 /tmp/gki66-build2.log; fi