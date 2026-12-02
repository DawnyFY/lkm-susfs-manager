#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
T=/root/kb/6.6
F=/root/kb/bl-final.5ha6bewf/artifacts/build-android15-6.6.ITWfmF/input
K=$REPO/source/upstream-lkm/kernel
rm -rf /tmp/kern-frozen; cp -a "$F" /tmp/kern-frozen
echo "frozen files: $(ls /tmp/kern-frozen | wc -l)"
cp -f "$T/.config" /tmp/cfg66.audit
sed -i 's|^CONFIG_LOCALVERSION=.*|CONFIG_LOCALVERSION="-4k"|' "$T/.config"
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig >/dev/null 2>&1
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- prepare >/dev/null 2>&1
echo "release=$(cat $T/include/config/kernel.release)"
mv "$K" /tmp/kernel.cur
cp -a /tmp/kern-frozen "$K"
cd $REPO && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android15-6.6 "$T" /tmp/fork-audit > /tmp/audit-build.log 2>&1; echo "build rc=$?"
rm -rf "$K"; mv /tmp/kernel.cur "$K"
cp -f /tmp/cfg66.audit "$T/.config"
make -C "$T" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- prepare >/dev/null 2>&1
A=/tmp/fork-audit/susfs_guard_lkm-android15-6.6.ko
B=/mnt/d/aimod/ksu-audit/lkm54-port/device-evidence/old66.ko
if [ -f "$A" ]; then
  echo "rebuilt-frozen: $(stat -c%s $A) bytes  sha=$(sha256sum $A|cut -c1-16)"
  echo "official(old) : $(stat -c%s $B) bytes  sha=$(sha256sum $B|cut -c1-16)"
  echo "sections rebuilt: $(aarch64-linux-gnu-readelf -SW $A | grep -cE "^s+[" )  official: $(aarch64-linux-gnu-readelf -SW $B | grep -cE "^s+[" )"
  echo "BTF rebuilt: $(aarch64-linux-gnu-readelf -SW $A | grep -c .BTF)  official: $(aarch64-linux-gnu-readelf -SW $B | grep -c .BTF)"
else tail -6 /tmp/audit-build.log; fi
