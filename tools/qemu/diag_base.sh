#!/bin/bash
for k in android13-5.15 android14-6.1 android15-6.6 android17-6.18 android16-6.12; do
  f=/tmp/qemu-matrix-20261201/$k.log
  echo "=== $k ($(stat -c%s "$f" 2>/dev/null || echo missing) bytes)"
  [ -f "$f" ] && tail -8 "$f"
done
