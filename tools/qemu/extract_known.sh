#!/bin/bash
Z=/mnt/d/aimod/ksu-audit/release-repo/dist/susfs_allinone-1.3.3-ui-fix.zip
rm -rf /tmp/uifix; mkdir -p /tmp/uifix
unzip -o -q "$Z" "lib/fork/*" -d /tmp/uifix
ls -l /tmp/uifix/lib/fork/ | head -10
echo "=== 6.6 哈希对比"
sha256sum /tmp/uifix/lib/fork/susfs_guard_lkm-android15-6.6.ko 2>/dev/null
echo "known-good(device): 2a9fb55a0cf8e76c040880f2..."
echo "=== devicetree 字样: $(strings -a /tmp/uifix/lib/fork/susfs_guard_lkm-android15-6.6.ko 2>/dev/null | grep -c devicetree)"
echo "=== spoof_prop 字样: $(strings -a /tmp/uifix/lib/fork/susfs_guard_lkm-android15-6.6.ko 2>/dev/null | grep -c spoof_prop)"
