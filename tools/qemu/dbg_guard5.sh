#!/bin/bash
K=/tmp/fork-guard8/susfs_guard_lkm-android15-6.6.ko
echo "ko: $(stat -c%s $K 2>/dev/null)"
echo "raw grep: $(grep -a -c "folio page-cache" $K 2>/dev/null || echo 0)"
echo "strings: $(strings -a $K | grep -c "folio page-cache")"
echo "--- 所有含 6.1 的字符串:"; strings -a $K | grep -n "6\.1" | head -5
echo "--- spoof_prop 相关字符串:"; strings -a $K | grep -iE "spoof_prop|folio|filp_open" | head -8
