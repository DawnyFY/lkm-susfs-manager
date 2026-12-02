#!/bin/bash
A=/mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66.ko
B=/mnt/d/aimod/ksu-audit/release-repo/module/lib/fork/susfs_guard_lkm-android15-6.6.ko
echo "== sections in old"; aarch64-linux-gnu-readelf -SW "$A" | awk "{print \$2}" | grep -E "^\." | head -20
echo "== sections in new"; aarch64-linux-gnu-readelf -SW "$B" | awk "{print \$2}" | grep -E "^\." | head -20
echo "== tree config CFI"; grep -E "^CONFIG_(CFI|LTO|SHADOW_CALL)" /root/kb/6.6/.config 2>/dev/null
