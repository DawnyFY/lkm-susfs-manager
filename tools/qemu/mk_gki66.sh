#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
T=/tmp/gki66
rm -rf "$T"; cp -a /root/kb/6.6 "$T" 2>/dev/null || true
du -sh "$T" 2>/dev/null | cut -f1
cd "$T"
# 用生产 GKI 配置，而不是测试树配置
make ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- gki_defconfig > /tmp/gki66-def.log 2>&1; echo "gki_defconfig rc=$?"
make ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- prepare > /tmp/gki66-prep.log 2>&1; echo "prepare rc=$?"
echo "release=$(cat include/config/kernel.release 2>/dev/null)"
grep -E "^CONFIG_(KASAN|CFI_CLANG|SHADOW_CALL_STACK|LOCALVERSION)=" .config | head -5
