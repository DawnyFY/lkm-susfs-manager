#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
OUT=/tmp/fork-final
rm -rf "$OUT"; mkdir -p "$OUT"
declare -A T=(
 [android12-5.10]=/root/kb/trees/x-android12-5.10
 [android13-5.10]=/root/kb/trees/x-android13-5.10
 [android13-5.15]=/root/kb/trees/x-android13-5.15
 [android14-5.15]=/root/kb/trees/x-android14-5.15
 [android14-6.1]=/root/kb/trees/f-android14-6.1
 [android15-6.6]=/root/kb/6.6
 [android16-6.12]=/root/kb/trees/x-android16-6.12
 [android17-6.18]=/root/kb/trees/x-android17-6.18)
for K in android12-5.10 android13-5.10 android13-5.15 android14-5.15 android14-6.1 android15-6.6 android16-6.12 android17-6.18; do
  TREE=${T[$K]}
  echo "=== $K ($TREE)"
  cp -f "$TREE/.config" /tmp/cfg-$K.bak 2>/dev/null
  if grep -qE "^CONFIG_KASAN=y" "$TREE/.config" 2>/dev/null; then
    for o in KASAN KASAN_INLINE KASAN_OUTLINE KASAN_GENERIC KASAN_SW_TAGS KASAN_STACK KASAN_VMALLOC KASAN_MODULE_TEST; do
      "$TREE/scripts/config" --file "$TREE/.config" -d "$o" 2>/dev/null || true
    done
    make -C "$TREE" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/dev/null 2>&1 || true
    echo "  kasan now: $(grep -cE "^CONFIG_KASAN=y" $TREE/.config)"
  else
    echo "  (no kasan in config)"
  fi
  ( cd $REPO && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh "$K" "$TREE" "$OUT" > "$OUT/log-$K.txt" 2>&1 )
  if [ -f "$OUT/susfs_guard_lkm-$K.ko" ]; then
    n=$(aarch64-linux-gnu-readelf -sW "$OUT/susfs_guard_lkm-$K.ko" | awk '$7=="UND"{print $8}' | sort -u | wc -l)
    k=$(aarch64-linux-gnu-readelf -sW "$OUT/susfs_guard_lkm-$K.ko" | awk '$7=="UND"{print $8}' | grep -c kasan || true)
    echo "  OK $(stat -c%s $OUT/susfs_guard_lkm-$K.ko) bytes, undef=$n, kasan-refs=$k"
  else echo "  FAILED"; tail -4 "$OUT/log-$K.txt"; fi
  cp -f /tmp/cfg-$K.bak "$TREE/.config" 2>/dev/null || true
done
