#!/bin/bash
set -u
T=/root/kb/6.6
REPO=/mnt/d/aimod/ksu-audit/release-repo
cp -f "$T/.config" /tmp/cfg66.btf.bak
echo "=== 现有 BTF 相关配置:"; grep -E "^CONFIG_DEBUG_INFO" "$T/.config" | head -6
"$T/scripts/config" --file "$T/.config" -e DEBUG_INFO -e DEBUG_INFO_DWARF5 -e DEBUG_INFO_BTF -e DEBUG_INFO_BTF_MODULES 2>/dev/null || true
sed -i 's|^CONFIG_LOCALVERSION=.*|CONFIG_LOCALVERSION="-4k"|' "$T/.config"
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/dev/null 2>&1
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- prepare >/dev/null 2>&1
echo "=== 生效后:"; grep -E "^CONFIG_DEBUG_INFO(_BTF|_BTF_MODULES|_DWARF5)?=" "$T/.config"
cd $REPO && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android15-6.6 "$T" /tmp/fork-btf > /tmp/btf.log 2>&1; echo "build rc=$?"
K=/tmp/fork-btf/susfs_guard_lkm-android15-6.6.ko
if [ -f "$K" ]; then echo "size=$(stat -c%s $K) BTF=$(aarch64-linux-gnu-readelf -SW $K | grep -c \.BTF) sections=$(aarch64-linux-gnu-readelf -SW $K | sed -n "s/^ *\[ *[0-9]*\] \([^ ]*\).*/\1/p" | grep -v "^$" | wc -l)"; else grep -m5 -E "error|Error" /tmp/btf.log; fi
cp -f /tmp/cfg66.btf.bak "$T/.config"
