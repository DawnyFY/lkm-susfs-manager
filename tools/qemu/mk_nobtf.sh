#!/bin/bash
set -u
A=/mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66.ko
B=/mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66-nobtf.ko
cp -f "$A" "$B"
aarch64-linux-gnu-objcopy --remove-section=.BTF "$B"
echo "original: $(stat -c%s $A) sections=$(aarch64-linux-gnu-readelf -SW $A | sed -n "s/^ *\[ *[0-9]*\] \([^ ]*\).*/\1/p" | grep -v "^$" | wc -l) BTF=$(aarch64-linux-gnu-readelf -SW $A | grep -c \.BTF)"
echo "nobtf   : $(stat -c%s $B) sections=$(aarch64-linux-gnu-readelf -SW $B | sed -n "s/^ *\[ *[0-9]*\] \([^ ]*\).*/\1/p" | grep -v "^$" | wc -l) BTF=$(aarch64-linux-gnu-readelf -SW $B | grep -c \.BTF)"
echo "=== 未定义符号是否仍一致: $(aarch64-linux-gnu-readelf -sW $B | awk '$7=="UND"{print $8}' | sort -u | wc -l)"
