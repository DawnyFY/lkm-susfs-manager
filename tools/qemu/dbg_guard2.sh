#!/bin/bash
D=/tmp/fork-guard8/build-android15-6.6.b1Ykqv/input
echo "=== 冻结输入里是否有 guard: $(grep -c "KERNEL_VERSION(6, 1, 0)" $D/spoof_prop.c 2>/dev/null)"
echo "=== 冻结输入文件时间: $(stat -c %y $D/spoof_prop.c 2>/dev/null)"
echo "=== 仓库源码时间: $(stat -c %y /mnt/d/aimod/ksu-audit/release-repo/source/upstream-lkm/kernel/spoof_prop.c)"
echo "=== 冻结副本的头文件? "; ls $D | head -5
