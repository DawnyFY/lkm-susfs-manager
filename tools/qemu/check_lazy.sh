#!/bin/bash
K=/tmp/fork-lazy66/susfs_guard_lkm-android15-6.6.ko
aarch64-linux-gnu-readelf -sW "$K" | awk '$7=="UND"{print $8}' | sort -u > /tmp/und_lazy.txt
echo "undef=$(wc -l < /tmp/und_lazy.txt) (old=126)"
echo "extra:"; comm -13 /tmp/und_old.txt /tmp/und_lazy.txt | sed "s/^/  + /"
echo "missing:"; comm -23 /tmp/und_old.txt /tmp/und_lazy.txt | sed "s/^/  - /"
echo "spoof_prop syms: $(aarch64-linux-gnu-readelf -sW "$K" | grep -c spoof_prop)"
