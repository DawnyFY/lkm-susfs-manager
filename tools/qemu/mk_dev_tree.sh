#!/bin/bash
set -u
SRC=/root/kb/trees/x-android15-6.6-src
[ -d "$SRC" ] || SRC=/mnt/d/kernel-src/android15-6.6-src
O=/tmp/gkidev-6.6
echo "src=$SRC"
rm -rf "$O"; mkdir -p "$O"
zcat /mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/config-device-15u.gz > "$O/.config"
MAKE="make -C $SRC O=$O ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu-"
echo "== olddefconfig"
$MAKE olddefconfig > "$O/def.log" 2>&1; echo "rc=$?"; tail -2 "$O/def.log"
echo "== version"
grep -m1 "^VERSION|^PATCHLEVEL|^SUBLEVEL" "$SRC/Makefile" | tr "\n" " "; echo
echo "== prepare"
$MAKE prepare > "$O/prep.log" 2>&1; echo "rc=$?"; grep -m2 "error:" "$O/prep.log" || true
echo "== modules_prepare"
$MAKE modules_prepare > "$O/mprep.log" 2>&1; echo "rc=$?"
echo "== kernel.release: $(cat $O/include/config/kernel.release 2>/dev/null)"
echo "== CFI/SCS in effective config"
grep -cE "^CONFIG_(CFI_CLANG|SHADOW_CALL_STACK)=y" "$O/.config"
