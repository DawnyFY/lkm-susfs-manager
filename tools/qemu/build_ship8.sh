#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
OUT=/tmp/fork-ship
mkdir -p "$OUT"
build_one() {
  KMI=$1; TREE=$2
  echo "=== $KMI  tree=$TREE"
  if [ ! -d "$TREE" ]; then echo "  NO TREE"; return 1; fi
  if grep -qE "^CONFIG_KASAN=y" "$TREE/.config" 2>/dev/null; then
    "$TREE/scripts/config" --file "$TREE/.config" -d KASAN -d KASAN_HW_TAGS -d KASAN_VMALLOC -d KASAN_INLINE -d KASAN_OUTLINE -d KASAN_GENERIC >/dev/null 2>&1
    make -C "$TREE" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig > "$OUT/cfg-$KMI.log" 2>&1
    echo "  kasan disabled, autoconf=$(grep -c "^#define CONFIG_KASAN" "$TREE/include/generated/autoconf.h" 2>/dev/null)"
  fi
  make -C "$TREE" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- prepare >> "$OUT/cfg-$KMI.log" 2>&1
  make -C "$TREE" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- modules_prepare >> "$OUT/cfg-$KMI.log" 2>&1
  ( cd "$REPO" && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh "$KMI" "$TREE" "$OUT" > "$OUT/build-$KMI.log" 2>&1 )
  K=$OUT/susfs_guard_lkm-$KMI.ko
  if [ -f "$K" ]; then
    n=$(aarch64-linux-gnu-readelf -sW "$K" | awk '$7=="UND"{print $8}' | sort -u | wc -l)
    ks=$(aarch64-linux-gnu-readelf -sW "$K" | awk '$7=="UND"{print $8}' | grep -c kasan)
    echo "  OK size=$(stat -c%s $K) undef=$n kasan=$ks"
  else
    echo "  FAILED"; tail -6 "$OUT/build-$KMI.log"
  fi
}
build_one android12-5.10   /root/kb/trees/x-android12-5.10
build_one android13-5.10   /root/kb/trees/x-android13-5.10
build_one android13-5.15   /root/kb/trees/x-android13-5.15
build_one android14-5.15   /root/kb/trees/x-android14-5.15
build_one android14-6.1    /root/kb/trees/f-android14-6.1
build_one android15-6.6    /root/kb/6.6
build_one android16-6.12   /root/kb/trees/x-android16-6.12
build_one android17-6.18   /root/kb/trees/x-android17-6.18
echo "=== done"
