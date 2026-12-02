#!/bin/bash
set -u
build_clang() {
  KMI=$1; SRC=$2; O=/tmp/gkibuild-$KMI
  echo "=== $KMI (clang)"
  rm -rf "$O"; mkdir -p "$O"
  make -C "$SRC" O="$O" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- gki_defconfig > "$O/defconfig.log" 2>&1 || { echo "  defconfig FAILED"; tail -4 "$O/defconfig.log"; return 1; }
  make -C "$SRC" O="$O" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- prepare > "$O/prepare.log" 2>&1 || { echo "  prepare FAILED"; grep -m3 -E "error:" "$O/prepare.log"; return 1; }
  make -C "$SRC" O="$O" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- modules_prepare > "$O/prepare2.log" 2>&1 || { echo "  modules_prepare FAILED"; grep -m3 -E "error:" "$O/prepare2.log"; return 1; }
  ( cd /mnt/d/aimod/ksu-audit/release-repo && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh "$KMI" "$O" /tmp/fork-133-build > /tmp/fork-133-build/log-$KMI.txt 2>&1 )
  if [ -f "/tmp/fork-133-build/susfs_guard_lkm-$KMI.ko" ]; then echo "  OK $(stat -c%s /tmp/fork-133-build/susfs_guard_lkm-$KMI.ko)"; else echo "  BUILD FAILED"; tail -6 /tmp/fork-133-build/log-$KMI.txt; fi
}
build_clang android16-6.12 /mnt/d/kernel-src/android16-6.12-src
build_clang android17-6.18 /mnt/d/kernel-src/android17-6.18-src
ls -l /tmp/fork-133-build/*.ko
