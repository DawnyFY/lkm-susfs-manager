#!/bin/bash
for k in android14-6.1 android15-6.6 android16-6.12 android17-6.18; do
  f=/tmp/qemu-matrix-20261201/$k.log
  [ -f "$f" ] || { echo "$k (no log)"; continue; }
  p=$(grep -ac "^QEMU_TEST PASS " "$f"); x=$(grep -ac "^QEMU_TEST FAIL " "$f")
  v=$(grep -a "PASS:\|FAIL:" "$f" | tail -1)
  printf "%-18s %2s pass / %s fail | %s\n" "$k" "$p" "$x" "$v"
done
