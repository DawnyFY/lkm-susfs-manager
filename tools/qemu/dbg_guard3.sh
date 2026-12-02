#!/bin/bash
D=/tmp/fork-guard8/build-android15-6.6.b1Ykqv/input
O=$D/spoof_prop.o
echo "obj time: $(stat -c %y $O 2>/dev/null)"
echo "src time: $(stat -c %y $D/spoof_prop.c 2>/dev/null)"
echo "=== grep 原始字节"; grep -a -c "folio page-cache" "$O" 2>/dev/null || echo 0
echo "=== 预处理后是否保留该分支"; 
grep -c "KERNEL_VERSION(6, 1, 0)" "$D/spoof_prop.c"
