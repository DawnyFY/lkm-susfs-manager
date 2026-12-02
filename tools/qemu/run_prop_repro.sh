#!/bin/bash
# 用假属性区在 QEMU 中复现 spoof_prop 页改写路径，保留完整串口日志以取得崩溃栈。
set -euo pipefail
SRC_DIR=$(cd -- "$(dirname -- "$0")" && pwd)
: "${KDIR:?set KDIR}"
: "${MODULE_KO:?set MODULE_KO}"
: "${LOADER:?set LOADER}"
CC=${CC:-aarch64-linux-gnu-gcc}
WORK=${WORK:-/tmp/susfs-prop-repro}
mkdir -p -- "$WORK"
RUN=$(mktemp -d "$WORK/run.XXXXXX")
echo "Evidence: $RUN"
mkdir -p "$RUN/root"/{proc,sys,dev,tmp}
"$CC" -static -O2 -o "$RUN/root/init" "$SRC_DIR/init_prop.c"
cp -- "$MODULE_KO" "$RUN/root/mod.ko"
cp -- "$LOADER" "$RUN/root/loader"
chmod +x "$RUN/root/init" "$RUN/root/loader"
(cd "$RUN/root"; find . -print0 | cpio --null -o -H newc 2>"$RUN/cpio.log" | gzip -1 > "$RUN/initrd.cpio.gz")
rc=0
timeout -k 5 "${TIMEOUT:-90}" qemu-system-aarch64 \
    -M virt,gic-version=2 -cpu cortex-a72 -smp 2 -m 2048 \
    -kernel "$KDIR/arch/arm64/boot/Image" -initrd "$RUN/initrd.cpio.gz" \
    -append 'console=ttyAMA0 rdinit=/init loglevel=7 panic=1 oops=panic' \
    -net none -nographic -no-reboot > "$RUN/serial.log" 2>&1 || rc=$?
echo "qemu_exit=$rc log=$RUN/serial.log"
grep -a 'QEMU_TEST' "$RUN/serial.log" | tail -12 || true
