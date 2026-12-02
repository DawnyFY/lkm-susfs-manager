#!/bin/bash
# 可复现的官方 GKI 基线构建配方：每个 KMI 独立输出目录，gki_defconfig + 全量构建，
# 产出 Image/vmlinux/Module.symvers 三件套。缺任一件即判定未就绪，避免"看起来像官方构建"。
# 工具链统一 clang（与官方一致）：5.x 需显式 --target，6.x 用 LLVM=1。
# 支持增量续跑：.config 已存在时不删目录、不重跑 defconfig，直接 make 续上。
set -uo pipefail
KMI=${1:?KMI}; SRC=${2:?source tree}
BASE=${BASE:-/root/kb/base}
O="$BASE/$KMI"
JOBS=${JOBS:-10}
LOG="$BASE/logs/$KMI.log"
mkdir -p "$BASE" "$BASE/logs" "$BASE/out"

ready() { [ -s "$O/.config" ] && [ -s "$O/vmlinux" ] && \
          [ -s "$O/Module.symvers" ] && [ -s "$O/arch/arm64/boot/Image" ]; }
if ready; then echo "[skip] $KMI"; exit 0; fi

ver=$(make -s -C "$SRC" ARCH=arm64 kernelversion 2>/dev/null)
echo "[build] $KMI kernel $ver from $SRC" | tee -a "$LOG"

if [[ "$ver" == 5.* ]]; then
    TARCH=(ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
           CC="clang --target=aarch64-linux-gnu" LD=ld.lld AR=llvm-ar NM=llvm-nm
           OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump STRIP=llvm-strip)
else
    TARCH=(ARCH=arm64 LLVM=1 LLVM_IAS=1)
fi
echo "toolchain=${TARCH[*]}" >> "$LOG"

if [ ! -s "$O/.config" ]; then
    rm -rf "$O"; mkdir -p "$O"
    make -C "$SRC" O="$O" "${TARCH[@]}" gki_defconfig >> "$LOG" 2>&1 || { echo "[fail] $KMI defconfig"; exit 1; }
else
    echo "[resume] $KMI" | tee -a "$LOG"
fi

make -C "$SRC" O="$O" "${TARCH[@]}" -j"$JOBS" Image modules_prepare >> "$LOG" 2>&1
rc=$?
if ! ready; then echo "[fail] $KMI rc=$rc (missing artifact)"; grep -m3 "error:" "$LOG"; exit 1; fi

{
  echo "kmi=$KMI"; echo "source=$SRC"; echo "kernelrelease=$ver"
  echo "toolchain=${TARCH[*]}"
  echo "source_makefile_sha256=$(sha256sum "$SRC/Makefile" | cut -d' ' -f1)"
  echo "config_sha256=$(sha256sum "$O/.config" | cut -d' ' -f1)"
  echo "compiler=$(clang --version | head -1)"
  echo "defconfig=gki_defconfig"; echo "built=$(date -u +%FT%TZ)"
  for f in .config vmlinux Module.symvers arch/arm64/boot/Image; do
    printf 'artifact %s sha256=%s\n' "$f" "$(sha256sum "$O/$f" | cut -d' ' -f1)"
  done
} > "$O/PROVENANCE.txt"
echo "[ok] $KMI"
