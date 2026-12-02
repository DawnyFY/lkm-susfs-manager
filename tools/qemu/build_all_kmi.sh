#!/bin/bash
# Build the fork LKM for every KMI whose source tree is present locally.
set -u
OUT=/tmp/fork-133-build
mkdir -p "$OUT"
build_one() {
  KMI=$1; SRC=$2
  O=/tmp/gkibuild-$KMI
  echo "=== $KMI ($SRC)"
  mkdir -p "$O"
  if [ ! -f "$O/.config" ]; then
    make -C "$SRC" O="$O" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- gki_defconfig > "$O/defconfig.log" 2>&1 || { echo "  defconfig FAILED"; tail -3 "$O/defconfig.log"; return 1; }
  fi
  if [ ! -f "$O/include/generated/asm-offsets.h" ]; then
    make -C "$SRC" O="$O" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- prepare > "$O/prepare.log" 2>&1 || { echo "  prepare FAILED"; tail -3 "$O/prepare.log"; return 1; }
  fi
  if [ ! -f "$O/scripts/module.lds" ]; then
    make -C "$SRC" O="$O" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules_prepare > "$O/prepare2.log" 2>&1 || { echo "  modules_prepare FAILED"; tail -3 "$O/prepare2.log"; return 1; }
  fi
  ( cd /mnt/d/aimod/ksu-audit/release-repo && TOOLCHAIN=gcc JOBS=8 bash tools/qemu/build_fork.sh "$KMI" "$O" "$OUT" > "$OUT/log-$KMI.txt" 2>&1 )
  if [ -f "$OUT/susfs_guard_lkm-$KMI.ko" ]; then
    echo "  OK $(stat -c%s "$OUT/susfs_guard_lkm-$KMI.ko") bytes"
  else
    echo "  BUILD FAILED"; tail -5 "$OUT/log-$KMI.txt"
  fi
}
build_one android13-5.10 /mnt/d/kernel-src/android13-5.10-src
build_one android13-5.15 /mnt/d/kernel-src/android13-5.15-src
build_one android14-5.15 /mnt/d/kernel-src/android14-5.15-src
build_one android14-6.1  /mnt/d/kernel-src/android14-6.1-src
build_one android16-6.12 /mnt/d/kernel-src/android16-6.12-src
build_one android17-6.18 /mnt/d/kernel-src/android17-6.18-src
echo "=== results"
ls -l "$OUT"/*.ko 2>/dev/null
