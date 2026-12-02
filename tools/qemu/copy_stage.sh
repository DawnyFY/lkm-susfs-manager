#!/bin/bash
K=/tmp/fork-stage2/susfs_guard_lkm-android15-6.6.ko
ls -l "$K" || exit 1
cp -f "$K" /mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/stage66.ko && echo copied
