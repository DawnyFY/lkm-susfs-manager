#!/bin/bash
D=$(ls -dt /tmp/fork-final/build-android15-6.6.* 2>/dev/null | head -1)
echo "build dir: $D"
O=$(find "$D/input" -name "spoof_prop.o" | head -1)
echo "obj: $O"
[ -n "$O" ] && { aarch64-linux-gnu-readelf -sW "$O" | grep -i kasan; echo "--- relocs referencing kasan"; aarch64-linux-gnu-readelf -rW "$O" | grep -i kasan | head -5; }
