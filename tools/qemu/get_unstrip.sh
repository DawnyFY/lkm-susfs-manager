#!/bin/bash
set -u
D=$(ls -dt /tmp/fork-vm4k/build-android15-6.6.* 2>/dev/null | head -1)
echo "dir=$D"
ls -l "$D"/normalized.ko "$D"/stripped.ko 2>/dev/null
echo "sections normalized: $(aarch64-linux-gnu-readelf -SW "$D/normalized.ko" | grep -cE "\.BTF|eh_frame")"
echo "sections stripped  : $(aarch64-linux-gnu-readelf -SW "$D/stripped.ko" | grep -cE "\.BTF|eh_frame")"
cp -f "$D/normalized.ko" /mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/unstrip66.ko
ls -l /mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/unstrip66.ko
