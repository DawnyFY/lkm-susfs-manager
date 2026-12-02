#!/bin/bash
F=/root/kb/bl-final.5ha6bewf/artifacts/build-android15-6.6.ITWfmF/input
C=/mnt/d/aimod/ksu-audit/release-repo/source/upstream-lkm/kernel
echo "frozen dir: $F"; ls "$F" | head -5
echo "=== devicetree in frozen bl_hide.c: $(grep -c devicetree "$F/bl_hide.c" 2>/dev/null)"
echo "=== devicetree in current bl_hide.c: $(grep -c devicetree "$C/bl_hide.c")"
echo "=== spoof_prop in frozen: $(grep -c spoof_prop "$F/susfs_main.c" 2>/dev/null)"
echo "=== spoof_prop in current: $(grep -c spoof_prop "$C/susfs_main.c")"
echo "=== diff bl_hide.c"
diff -u "$F/bl_hide.c" "$C/bl_hide.c" | head -60
echo "=== diff susfs_main.c"
diff -u "$F/susfs_main.c" "$C/susfs_main.c" | head -40
echo "=== diff Makefile"
diff -u "$F/Makefile" "$C/Makefile" | head -20
