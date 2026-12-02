#!/bin/bash
A=/mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66-nobtf.ko
B=/tmp/fork-audit/susfs_guard_lkm-android15-6.6.ko
echo "official-nobtf : $(stat -c%s $A)  $(sha256sum $A | cut -c1-24)"
echo "frozen-rebuild : $(stat -c%s $B)  $(sha256sum $B | cut -c1-24)"
echo "=== 段尺寸对比（名称 大小）"
for f in "$A" "$B"; do echo "--- $(basename $f)"; aarch64-linux-gnu-readelf -SW "$f" | sed -n "s/^ *\[ *[0-9]*\] \([^ ]*\) *[A-Z]* *[0-9a-f]* *[0-9a-f]* *\([0-9a-f]*\).*/\1 \2/p" | grep -E "^(\.text|\.rodata|\.data|\.bss|\.init)" | head -8; done
echo "=== 相同段尺寸的差异数:"
diff <(aarch64-linux-gnu-readelf -SW "$A" | sed -n "s/^ *\[ *[0-9]*\] \([^ ]*\).*/\1/p") <(aarch64-linux-gnu-readelf -SW "$B" | sed -n "s/^ *\[ *[0-9]*\] \([^ ]*\).*/\1/p") | head -10
