#!/bin/bash
OUT=/tmp/fork-133-build
echo "=== tree"
ls -1 $OUT
echo "=== ko files"
find $OUT -maxdepth 2 -name '*.ko' -printf '%TY-%Tm-%Td %TH:%TM %s %p\n' 2>/dev/null
echo "=== symbols in the built module"
KO=$(find $OUT -name 'susfs_guard_lkm-6.6.ko' | head -1)
echo "ko=$KO"
[ -n "$KO" ] && { aarch64-linux-gnu-readelf -sW "$KO" | grep -cE 'spoof_prop|bl_mrb|prop_spoof'; aarch64-linux-gnu-readelf -SW "$KO" | grep -E '__versions|this_module' | head -3; }
