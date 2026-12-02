#!/bin/bash
# Run under Linux/WSL. Each invocation preserves its inputs and full serial log.
set -euo pipefail
SRC_DIR=$(cd -- "$(dirname -- "$0")" && pwd)
: "${KDIR:?set KDIR to the built arm64 kernel tree}"
: "${MODULE_KO:?set MODULE_KO to the exact artifact to test}"
: "${LOADER:?set LOADER to a static aarch64 susfs_insmod executable}"
CC=${CC:-aarch64-linux-gnu-gcc}
READELF=${READELF:-aarch64-linux-gnu-readelf}
QEMU=${QEMU:-qemu-system-aarch64}
WORK=${WORK:-/tmp/susfs-qemu}
IMAGE="$KDIR/arch/arm64/boot/Image"
for f in "$IMAGE" "$MODULE_KO" "$LOADER"; do test -s "$f"; done
headers=$("$READELF" -hl "$LOADER")
if [[ "$headers" != *AArch64* || "$headers" == *INTERP* ]]; then
    echo 'LOADER must be static AArch64 (no Android linker dependency)' >&2
    exit 2
fi
mkdir -p -- "$WORK"
RUN=$(mktemp -d "$WORK/run.XXXXXX")
echo "Evidence: $RUN"
mkdir -p "$RUN/root"/{proc,sys,dev,tmp}
"$CC" -static -O2 -Wall -Wextra -Werror -o "$RUN/root/init" "$SRC_DIR/init.c"
cp -- "$MODULE_KO" "$RUN/root/mod.ko"
cp -- "$LOADER" "$RUN/root/loader"
chmod +x "$RUN/root/init" "$RUN/root/loader"
python3 - "$RUN" "$IMAGE" "$MODULE_KO" "$LOADER" "$SRC_DIR" <<'PY'
import hashlib, json, pathlib, sys
run, image, module, loader, src = map(pathlib.Path, sys.argv[1:])
def describe(path):
    return dict(path=str(path.resolve()), size=path.stat().st_size,
                sha256=hashlib.file_digest(path.open('rb'), 'sha256').hexdigest())
paths = dict(image=image, module=module, loader=loader, init=run/'root/init',
             init_source=src/'init.c', runner=src/'run.sh', verifier=src/'verify_log.py')
(run/'inputs.json').write_text(json.dumps({k: describe(v) for k,v in paths.items()}, indent=2)+'\n')
assert describe(module)['sha256'] == describe(run/'root/mod.ko')['sha256']
assert describe(loader)['sha256'] == describe(run/'root/loader')['sha256']
PY
(cd "$RUN/root"; find . -print0 | cpio --null -o -H newc 2>"$RUN/cpio.log" | gzip -1 > "$RUN/initrd.cpio.gz")
rc=0
timeout -k 5 "${TIMEOUT:-120}" "$QEMU" \
    -M virt,gic-version=2 -cpu cortex-a72 -smp 2 -m 2048 \
    -kernel "$IMAGE" -initrd "$RUN/initrd.cpio.gz" \
    -append 'console=ttyAMA0 rdinit=/init loglevel=6 panic=1' \
    -net none -nographic -no-reboot > "$RUN/serial.log" 2>&1 || rc=$?
printf '%s\n' "$rc" > "$RUN/qemu.exit"
grep -a '^QEMU_TEST ' "$RUN/serial.log" || true
python3 "$SRC_DIR/verify_log.py" "$RUN/serial.log" "$rc" | tee "$RUN/verdict.txt"
