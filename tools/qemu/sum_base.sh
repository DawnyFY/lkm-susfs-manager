#!/bin/bash
for f in /tmp/qemu-matrix-20261201/*.log; do
  k=$(basename "$f" .log)
  p=$(grep -ac "^QEMU_TEST PASS " "$f")
  x=$(grep -ac "^QEMU_TEST FAIL " "$f")
  r=$(grep -a "RESULT=" "$f" | tail -1)
  printf "%-20s %2s pass / %s fail | %s\n" "$k" "$p" "$x" "$r"
done
echo "--- qemu running:"; pgrep -c qemu-system-aarch64 2>/dev/null || echo 0
