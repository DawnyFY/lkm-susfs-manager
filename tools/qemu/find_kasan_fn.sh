#!/bin/bash
O=$(find /tmp/fork-fix2 -name spoof_prop.o | head -1)
echo "obj=$O"
aarch64-linux-gnu-objdump -dr "$O" 2>/dev/null | grep -B40 "kasan_flag_enabled" | grep -E "^[0-9a-f]+ <|kasan_flag_enabled" | tail -8
