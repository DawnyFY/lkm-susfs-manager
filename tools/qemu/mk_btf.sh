#!/bin/bash
set -u
D=$(ls -dt /tmp/fork-vm4k/build-android15-6.6.* | head -1)
IN="$D/input/susfs_guard_lkm.ko"
OUT=/tmp/btf-test.ko
P=/tmp/btf-test.BTF
echo "in=$(stat -c%s $IN) BTF=$(aarch64-linux-gnu-readelf -SW $IN | grep -c \.BTF)"
# 1) 从带调试信息的模块生成独立 BTF
pahole --btf_encode_detached="$P" "$IN" 2>&1 | tail -3
ls -l "$P" 2>/dev/null
# 2) 先剥调试段，再插回 .BTF
aarch64-linux-gnu-objcopy --strip-debug "$IN" "$OUT.nodbg"
aarch64-linux-gnu-objcopy --add-section .BTF="$P" --set-section-flags .BTF=alloc,readonly "$OUT.nodbg" "$OUT"
echo "out=$(stat -c%s $OUT) BTF=$(aarch64-linux-gnu-readelf -SW $OUT | grep -c \.BTF) sections=$(aarch64-linux-gnu-readelf -SW $OUT | sed -n "s/^ *\[ *[0-9]*\] \([^ ]*\).*/\1/p" | grep -v "^$" | wc -l)"
echo "=== 与官方段集合差异:"
aarch64-linux-gnu-readelf -SW "$OUT" | sed -n "s/^ *\[ *[0-9]*\] \([^ ]*\).*/\1/p" | grep -v "^$" | sort > /tmp/s_new.txt
comm -3 /tmp/sec_old.txt /tmp/s_new.txt | head -10
echo "=== 未定义符号: $(aarch64-linux-gnu-readelf -sW $OUT | awk '$7=="UND"{print $8}' | sort -u | wc -l)"
cp -f "$OUT" /mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/btf66.ko && echo copied
