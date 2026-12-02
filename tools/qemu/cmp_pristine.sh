#!/bin/bash
A=/tmp/fork-pristine/susfs_guard_lkm-android15-6.6.ko
B=/tmp/fork-vm4k/susfs_guard_lkm-android15-6.6.ko
echo "pristine: $(stat -c%s $A)  sha=$(sha256sum $A | cut -c1-16)"
echo "ours    : $(stat -c%s $B)  sha=$(sha256sum $B | cut -c1-16)"
echo "--- devicetree string in pristine: $(strings -a $A | grep -c devicetree)"
echo "--- devicetree string in ours    : $(strings -a $B | grep -c devicetree)"
echo "--- spoof_prop in pristine: $(strings -a $A | grep -c spoof_prop)"
echo "--- spoof_prop in ours    : $(strings -a $B | grep -c spoof_prop)"
echo "--- undef counts: pristine=$(aarch64-linux-gnu-readelf -sW $A | awk '$7=="UND"{print $8}' | sort -u | wc -l) ours=$(aarch64-linux-gnu-readelf -sW $B | awk '$7=="UND"{print $8}' | sort -u | wc -l)"
