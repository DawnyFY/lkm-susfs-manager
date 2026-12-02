#!/bin/bash
D=/tmp/fork-guard8/build-android15-6.6.b1Ykqv/input
echo "=== 冻结 spoof_prop.c 中 LINUX_VERSION 相关行"
grep -n "LINUX_VERSION\|spoof_prop_missing = \"folio" "$D/spoof_prop.c" | head -6
echo "=== 仓库源码同项"
grep -n "LINUX_VERSION\|spoof_prop_missing = \"folio" /mnt/d/aimod/ksu-audit/release-repo/source/upstream-lkm/kernel/spoof_prop.c | head -6
echo "=== 两者 md5"; md5sum "$D/spoof_prop.c" /mnt/d/aimod/ksu-audit/release-repo/source/upstream-lkm/kernel/spoof_prop.c
