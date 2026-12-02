#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
OUT=/tmp/fork-133-build
build() { KMI=$1; TREE=$2;
  echo "=== $KMI <- $TREE"
  ( cd $REPO && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh "$KMI" "$TREE" "$OUT" > "$OUT/log2-$KMI.txt" 2>&1 )
  if [ -f "$OUT/susfs_guard_lkm-$KMI.ko" ]; then echo "  OK $(stat -c%s $OUT/susfs_guard_lkm-$KMI.ko)"; else echo "  FAILED"; tail -5 "$OUT/log2-$KMI.txt"; fi
}
build android14-6.1  /root/kb/trees/f-android14-6.1
build android15-6.6  /root/kb/6.6
build android16-6.12 /root/kb/trees/x-android16-6.12
build android17-6.18 /root/kb/trees/x-android17-6.18
echo "=== copy into module/lib/fork"
for K in android14-6.1 android15-6.6 android16-6.12 android17-6.18; do cp -f "$OUT/susfs_guard_lkm-$K.ko" "$REPO/module/lib/fork/susfs_guard_lkm-$K.ko"; done
ls -l $REPO/module/lib/fork/*.ko
