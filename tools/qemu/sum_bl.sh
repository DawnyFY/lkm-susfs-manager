#!/bin/bash
OUT=/tmp/qemu-bl-matrix-20261201
for K in android12-5.10 android13-5.10 android13-5.15 android14-5.15 android14-6.1 android15-6.6 android16-6.12 android17-6.18; do
  f=$OUT/$K.log
  if [ ! -f "$f" ]; then printf "%-18s (no log)\n" "$K"; continue; fi
  printf "%-18s %2s pass / %s fail | %s\n" "$K" "$(grep -ac "^QEMU_TEST PASS " "$f")" "$(grep -ac "^QEMU_TEST FAIL " "$f")" "$(grep -a "PASS:\|FAIL:" "$f" | tail -1)"
done
