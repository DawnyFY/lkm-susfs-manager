#!/bin/bash
A=/mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66-nobtf.ko
B=/tmp/fork-audit/susfs_guard_lkm-android15-6.6.ko
syms() { aarch64-linux-gnu-readelf -sW "$1" | awk '$4=="FUNC" && $3!="UND" {print $8, $3}' | sort; }
syms "$A" > /tmp/sym_old.txt; syms "$B" > /tmp/sym_new.txt
echo "func count: old=$(wc -l < /tmp/sym_old.txt) new=$(wc -l < /tmp/sym_new.txt)"
echo "=== 尺寸不同的函数:"
join /tmp/sym_old.txt /tmp/sym_new.txt | awk '$2!=$3 {print "  "$1" old="$2" new="$3}' | head -20
echo "=== 仅一方有的函数:"
comm -3 <(cut -d" " -f1 /tmp/sym_old.txt) <(cut -d" " -f1 /tmp/sym_new.txt) | head -10
