#!/bin/bash
set -u
T=/root/kb/6.6
cp -f "$T/.config" /tmp/cfg66.bak
echo "before: $(grep -cE "^CONFIG_KASAN=y" $T/.config)"
$T/scripts/config --file "$T/.config" -d KASAN -d KASAN_HW_TAGS -d KASAN_VMALLOC -d KASAN_INLINE -d KASAN_OUTLINE -d KASAN_GENERIC
echo "after -d: $(grep -cE "^CONFIG_KASAN=y" $T/.config)  (lines: $(grep -E "^#? ?CONFIG_KASAN" $T/.config | head -3 | tr "\n" " "))"
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/tmp/od.log 2>&1; echo "olddefconfig rc=$?"
echo "after olddefconfig: $(grep -cE "^CONFIG_KASAN=y" $T/.config)"
grep -E "^CONFIG_KASAN" "$T/.config" | head -3