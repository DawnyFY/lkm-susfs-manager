#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
rm -rf /tmp/patchtest; mkdir -p /tmp/patchtest
cd $REPO && git archive HEAD | tar -x -C /tmp/patchtest
cd /tmp/patchtest
for p in source/upstream-lkm/patches/000*.patch; do
  if patch -p1 --forward --silent < "$p" >/dev/null 2>&1; then echo "applied $(basename $p)"; else echo "FAILED  $(basename $p)"; fi
done
K=/tmp/patchtest/source/upstream-lkm/kernel
echo "=== 补丁后 bl_hide.c 是否存在: $(ls $K/bl_hide.c 2>/dev/null || echo no)"
if [ -f "$K/bl_hide.c" ]; then
  echo "补丁版 devicetree=$(grep -c devicetree $K/bl_hide.c)  我们版 devicetree=$(grep -c devicetree $REPO/source/upstream-lkm/kernel/bl_hide.c)"
  echo "=== diff（补丁版 vs 我们版）前 30 行:"
  diff -u "$K/bl_hide.c" "$REPO/source/upstream-lkm/kernel/bl_hide.c" | head -30
fi
