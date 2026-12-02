#!/bin/bash
echo "=== source includes"; head -20 /mnt/d/aimod/ksu-audit/release-repo/source/upstream-lkm/kernel/spoof_prop.c | grep -n include | head -14
D=$(ls -dt /tmp/fork-guard8/build-android15-6.6.* 2>/dev/null | head -1); echo "build=$D"
O=$(find "$D/input" -name spoof_prop.o 2>/dev/null | head -1); echo "obj=$O"
[ -n "$O" ] && { echo "string in obj: $(strings -a "$O" | grep -c "not implemented for 6.1")"; }
echo "=== LINUX_VERSION_CODE 在构建中的值"
grep -rn "define LINUX_VERSION_CODE" /tmp/src66dev/include/generated/uapi/linux/version.h 2>/dev/null | head -2
