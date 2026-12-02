#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
OUT=/tmp/fork-fix2
rm -rf "$OUT"; mkdir -p "$OUT"
echo "=== 单个 KMI 先做编译检查（6.6）"
cd $REPO && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android15-6.6 /root/kb/6.6 "$OUT" > "$OUT/log-66.txt" 2>&1
echo "rc=$?"
grep -E "error:|warning:" "$OUT/log-66.txt" | head -10
ls -l "$OUT"/*.ko 2>/dev/null
if [ -f "$OUT/susfs_guard_lkm-android15-6.6.ko" ]; then
  echo "=== 新 KO 的未定义符号（应与旧 KO 的 126 个一致）"
  aarch64-linux-gnu-readelf -sW "$OUT/susfs_guard_lkm-android15-6.6.ko" | awk '$7=="UND"{print $8}' | sort -u > /tmp/und_fix.txt
  echo "count=$(wc -l < /tmp/und_fix.txt)"
  echo "--- 与旧 KO 的差异"
  aarch64-linux-gnu-readelf -sW /mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66.ko | awk '$7=="UND"{print $8}' | sort -u > /tmp/und_old.txt
  comm -13 /tmp/und_old.txt /tmp/und_fix.txt | sed "s/^/  + /"
  comm -23 /tmp/und_old.txt /tmp/und_fix.txt | sed "s/^/  - /"
fi
