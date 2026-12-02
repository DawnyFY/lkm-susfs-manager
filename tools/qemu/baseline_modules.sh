#!/bin/bash
# 对每个已完成基线（三件套齐全）构建 fork LKM，并跑属性层 QEMU 复现。
# 结果写 /root/kb/base/out/<KMI>/，含 ko、构建日志、串口日志与判定行。
set -uo pipefail
BASE=${BASE:-/root/kb/base}
LOADER=${LOADER:-/root/kb/qemu-fix/loader}
REPO=/mnt/d/aimod/ksu-audit/release-repo
mkdir -p "$BASE/out"

ready() { [ -s "$1/vmlinux" ] && [ -s "$1/Module.symvers" ] && [ -s "$1/arch/arm64/boot/Image" ]; }

for d in "$BASE"/*/; do
  KMI=$(basename "$d"); [ "$KMI" = out ] && continue; [ "$KMI" = logs ] && continue
  if ! ready "$d"; then echo "[$KMI] baseline incomplete - skipped"; continue; fi
  OUT="$BASE/out/$KMI"; mkdir -p "$OUT"
  echo "=== $KMI module"
  ( cd "$REPO" && TOOLCHAIN=clang JOBS=12 bash tools/qemu/build_fork.sh "$KMI" "$d" "$OUT" > "$OUT/build.log" 2>&1 )
  KO="$OUT/susfs_guard_lkm-$KMI.ko"
  if [ ! -s "$KO" ]; then echo "[$KMI] MODULE BUILD FAILED"; grep -m3 "error:" "$OUT/build.log"; continue; fi
  echo "[$KMI] ko=$(stat -c%s "$KO") bytes"
  KDIR="$d" MODULE_KO="$KO" LOADER="$LOADER" TIMEOUT=90 \
    bash "$REPO/tools/qemu/run_prop_repro.sh" > "$OUT/qemu-repro.txt" 2>&1
  grep -aE "QEMU_TEST (load_rc|trigger)|CFI failure" "$OUT/qemu-repro.txt" | tail -4
done
echo "=== artifacts"
ls -l "$BASE/out"/*/*.ko 2>/dev/null | awk '{print $5, $9}'
