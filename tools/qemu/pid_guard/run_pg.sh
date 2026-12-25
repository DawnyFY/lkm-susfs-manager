#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Run generic_pid_guard 9-assertion QEMU regression test.
set -euo pipefail

SRC_DIR=$(cd -- "$(dirname -- "$0")" && pwd)
: "${KDIR:?set KDIR to the built arm64 kernel tree}"
: "${MODULE_KO:?set MODULE_KO to the exact generic_pid_guard.ko to test}"
CC=${CC:-aarch64-linux-gnu-gcc}
QEMU=${QEMU:-qemu-system-aarch64}
CPU=${QEMU_CPU:-max}
WORK=${WORK:-/tmp/pid-guard-qemu}
TIMEOUT=${TIMEOUT:-90}
IMAGE="$KDIR/arch/arm64/boot/Image"
test -s "$IMAGE"
test -s "$MODULE_KO"

mkdir -p -- "$WORK"
RUN=$(mktemp -d "$WORK/run.XXXXXX")
echo "Evidence: $RUN"
mkdir -p "$RUN/root"/{proc,sys,dev,tmp}
"$CC" -static -O2 -Wall -Wextra -Werror -o "$RUN/root/init" "$SRC_DIR/init_pg.c"
cp -- "$MODULE_KO" "$RUN/root/mod.ko"
chmod +x "$RUN/root/init"
(cd "$RUN/root"; find . -print0 | cpio --null -o -H newc 2>"$RUN/cpio.log" | gzip -1 > "$RUN/initrd.cpio.gz")

rc=0
timeout -k 5 "$TIMEOUT" "$QEMU" \
    -M virt,gic-version=2 -cpu "$CPU" -smp 2 -m 2048 \
    -kernel "$IMAGE" -initrd "$RUN/initrd.cpio.gz" \
    -append 'console=ttyAMA0 rdinit=/init loglevel=7 panic=1' \
    -net none -nographic -no-reboot </dev/null > "$RUN/serial.log" 2>&1 || rc=$?
printf '%s\n' "$rc" > "$RUN/qemu.exit"

tr -d '\r' < "$RUN/serial.log" | grep -a '^QEMU_PG ' || true
tr -d '\r' < "$RUN/serial.log" | grep -a 'generic_pid_guard:' || true

python3 - "$RUN/serial.log" "$rc" <<'PY'
import re, sys
log_path, rc = sys.argv[1], int(sys.argv[2])
text = open(log_path, "rb").read().decode("utf-8", "replace").replace("\r", "")
want = [
    "baseline", "load_auto", "normal_app", "uid_target",
    "comm_target1", "comm_target2", "exclude_override",
    "unload_restore", "kretprobe_mode",
]
passes = set(re.findall(r"^QEMU_PG PASS ([^:\s]+)", text, re.M))
fails = re.findall(r"^QEMU_PG FAIL .*", text, re.M)
missing = [w for w in want if w not in passes]
bad_pats = [
    "Internal error:", "Oops", "CFI failure", "Kernel panic",
    "BUG:", "KASAN:", "Unable to handle kernel",
]
bad_hits = [p for p in bad_pats if p in text]
ok = (rc == 0) and ("QEMU_PG FINAL PASS" in text) and not missing and not fails and not bad_hits
if ok:
    print(f"VERDICT: PASS (9/9 assertions, cpu_exit={rc}, zero kernel faults)")
else:
    print(f"VERDICT: FAIL (rc={rc}, missing={missing}, fails={fails}, bad_hits={bad_hits})")
    sys.exit(1)
PY
