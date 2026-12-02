#!/bin/bash
set -u
build_kmi() {
  KMI=$1; NAME=$2; O=/tmp/gkibuild-$KMI; SRC=/tmp/src-$KMI
  echo "=== $KMI"
  rm -rf "$SRC" "$O"
  cp -a /mnt/d/kernel-src/$NAME-src "$SRC" || { echo "  copy failed"; return 1; }
  mkdir -p "$O"
  make -C "$SRC" O="$O" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- gki_defconfig > "$O/defconfig.log" 2>&1 || { echo "  defconfig FAILED"; tail -4 "$O/defconfig.log"; return 1; }
  make -C "$SRC" O="$O" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- prepare > "$O/prepare.log" 2>&1 || { echo "  prepare FAILED"; grep -m3 "error:" "$O/prepare.log"; return 1; }
  make -C "$SRC" O="$O" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- modules_prepare > "$O/prepare2.log" 2>&1 || { echo "  modules_prepare FAILED"; grep -m3 "error:" "$O/prepare2.log"; return 1; }
  # build_fork.sh realpaths the KDIR; point it at the local copy
  ( cd /mnt/d/aimod/ksu-audit/release-repo && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh "$KMI" "$O" /tmp/fork-133-build > /tmp/fork-133-build/log-$KMI.txt 2>&1 )
  if [ -f "/tmp/fork-133-build/susfs_guard_lkm-$KMI.ko" ]; then echo "  OK $(stat -c%s /tmp/fork-133-build/susfs_guard_lkm-$KMI.ko)"; else echo "  BUILD FAILED"; tail -6 /tmp/fork-133-build/log-$KMI.txt; fi
  rm -rf "$SRC"
}
build_kmi android16-6.12 android16-6.12
build_kmi android17-6.18 android17-6.18
ls -l /tmp/fork-133-build/*.ko
