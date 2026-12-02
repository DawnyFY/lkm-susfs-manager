#!/bin/bash
K=/tmp/fork-guard3/susfs_guard_lkm-android15-6.6.ko
echo "size=$(stat -c%s "$K")"
echo "guard_msg=$(strings -a "$K" | grep -c "layer disabled")"
echo "folio_msg=$(strings -a "$K" | grep -c "folio page-cache")"
cp -f "$K" /mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/guard66.ko && echo copied