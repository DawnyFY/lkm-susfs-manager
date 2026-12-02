#!/bin/bash
echo "== loader"; ls -l /root/kb/qemu-fix/loader 2>/dev/null; file /root/kb/qemu-fix/loader 2>/dev/null | cut -c1-90
echo "== images"
for k in android12-5.10 android13-5.10 android13-5.15 android14-5.15 android14-6.1 android15-6.6 android16-6.12 android17-6.18; do
  f=/root/kb/trees/x-$k/arch/arm64/boot/Image
  if [ -f "$f" ]; then printf "  %-18s %10s\n" "$k" "$(stat -c%s $f)"; else echo "  $k MISSING"; fi
done
