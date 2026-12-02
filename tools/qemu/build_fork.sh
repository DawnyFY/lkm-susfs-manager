#!/bin/bash
# Usage: TOOLCHAIN=clang|gcc build_fork.sh KMI KERNEL_TREE OUTPUT_ROOT
set -euo pipefail
[ "$#" -eq 3 ] || { echo 'usage: build_fork.sh KMI KERNEL_TREE OUTPUT_ROOT' >&2; exit 2; }
KMI=$1; KDIR=$(realpath "$2"); OUT=$3
SRC_DIR=$(cd -- "$(dirname -- "$0")" && pwd)
REPO=$(cd "$SRC_DIR/../.." && pwd)
mkdir -p "$OUT"
OUT=$(realpath "$OUT")
BUILD=$(mktemp -d "$OUT/build-$KMI.XXXXXX")
INPUT="$BUILD/input"
python3 "$SRC_DIR/freeze_source.py" "$REPO/source/upstream-lkm/kernel" "$INPUT" "$BUILD/source.sha256"
args=(ARCH=arm64 KBUILD_MODPOST_WARN=1)
case "${TOOLCHAIN:-clang}" in
    clang) args+=(LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- CLANG_TRIPLE=aarch64-linux-gnu-
             KCFLAGS=-Wno-gnu-variable-sized-type-not-at-end);;
    gcc) args+=(CROSS_COMPILE=aarch64-linux-gnu- CC=aarch64-linux-gnu-gcc KCFLAGS=-std=gnu11);;
    *) echo 'TOOLCHAIN must be clang or gcc' >&2; exit 2;;
esac
if ! make -C "$KDIR" M="$INPUT" "${args[@]}" -j"${JOBS:-12}" modules > "$BUILD/build.log" 2>&1; then
    tail -25 "$BUILD/build.log" >&2
    exit 1
fi
python3 "$SRC_DIR/prepare_ko.py" "$INPUT/susfs_guard_lkm.ko" "$BUILD/normalized.ko"
aarch64-linux-gnu-strip --strip-debug -o "$BUILD/stripped.ko" "$BUILD/normalized.ko"
# 先核验输入与产物，再发布：否则哈希失败时仍会在输出目录留下一个看似成功的 KO。
[ -r "$KDIR/.config" ] || { echo "missing build input: $KDIR/.config; refusing to publish" >&2; exit 1; }
: > "$BUILD/inputs.sha256"
for f in "$KDIR/.config" "$KDIR/arch/arm64/boot/Image" "$KDIR/vmlinux" "$KDIR/Module.symvers"; do
    if [ -r "$f" ]; then sha256sum "$f" >> "$BUILD/inputs.sha256"
    else echo "ABSENT  $f" >> "$BUILD/inputs.sha256"; echo "warning: $f absent; CRC/modversion data unavailable" >&2; fi
done
sha256sum "$BUILD/stripped.ko" >> "$BUILD/inputs.sha256"
grep -c 'WARNING: modpost' "$BUILD/build.log" > "$BUILD/modpost-warnings.txt" || true
cp "$BUILD/stripped.ko" "$OUT/susfs_guard_lkm-$KMI.ko"
printf '%s
' "KMI=$KMI" "KDIR=$KDIR" "TOOLCHAIN=${TOOLCHAIN:-clang}" "JOBS=${JOBS:-12}" > "$BUILD/build.env"
echo "BUILT $KMI $BUILD"
