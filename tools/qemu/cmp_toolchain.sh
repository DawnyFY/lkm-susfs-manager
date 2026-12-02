#!/bin/bash
A=/mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66.ko
B=/tmp/fork-audit/susfs_guard_lkm-android15-6.6.ko
C=/tmp/fork-vm4k/build-android15-6.6.*/normalized.ko
echo "=== 官方旧 KO (.comment)"
aarch64-linux-gnu-readelf -p .comment "$A" 2>/dev/null | sed -n "3,6p"
echo "=== 我们重编冻结源码 (.comment)"
aarch64-linux-gnu-readelf -p .comment "$B" 2>/dev/null | sed -n "3,6p"
echo "=== 官方 KO 的 .BTF/.eh_frame"
aarch64-linux-gnu-readelf -SW "$A" | grep -E "\.BTF|eh_frame" 
echo "=== 我们的 .BTF/.eh_frame"
aarch64-linux-gnu-readelf -SW "$B" | grep -E "\.BTF|eh_frame" 
echo "=== 官方段数: $(aarch64-linux-gnu-readelf -SW "$A" | grep -cE "^  \[")  我们: $(aarch64-linux-gnu-readelf -SW "$B" | grep -cE "^  \[")"
