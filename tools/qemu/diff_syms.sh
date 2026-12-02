#!/bin/bash
A=/mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66.ko
B=/mnt/d/aimod/ksu-audit/release-repo/module/lib/fork/susfs_guard_lkm-android15-6.6.ko
aarch64-linux-gnu-readelf -sW "$A" | awk '$7=="UND"{print $8}' | sort -u > /tmp/und_old.txt
aarch64-linux-gnu-readelf -sW "$B" | awk '$7=="UND"{print $8}' | sort -u > /tmp/und_new.txt
echo "old undef: $(wc -l < /tmp/und_old.txt) | new undef: $(wc -l < /tmp/und_new.txt)"
echo "=== only in NEW (我们新增的符号依赖)"
comm -13 /tmp/und_old.txt /tmp/und_new.txt
echo "=== only in OLD"
comm -23 /tmp/und_old.txt /tmp/und_new.txt | head -20
