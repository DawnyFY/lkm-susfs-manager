#!/bin/bash
A=/mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66.ko
B=/tmp/fork-vm4k/build-android15-6.6.GJaEQg/normalized.ko
extract() { aarch64-linux-gnu-readelf -SW "$1" | sed -n "s/^ *\[ *[0-9]*\] \([^ ]*\).*/\1/p" | grep -v "^$"; }
extract "$A" > /tmp/sec_old.txt; extract "$B" > /tmp/sec_new.txt
echo "old sections=$(wc -l < /tmp/sec_old.txt)  new=$(wc -l < /tmp/sec_new.txt)"
echo "=== 仅官方有的段:"; comm -23 <(sort /tmp/sec_old.txt) <(sort /tmp/sec_new.txt)
echo "=== 仅我们有的段:"; comm -13 <(sort /tmp/sec_old.txt) <(sort /tmp/sec_new.txt)
