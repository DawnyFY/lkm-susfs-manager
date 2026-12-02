#!/bin/bash
echo "== 6.12 arm64 uapi asm listing (sample)"
ls /mnt/d/kernel-src/android16-6.12-src/arch/arm64/include/uapi/asm/ | head -20
echo "== x86-only markers present?"
for f in unistd_32.h unistd_x32.h ist.h unistd_64.h; do
  p=/mnt/d/kernel-src/android16-6.12-src/arch/arm64/include/uapi/asm/$f
  [ -f "$p" ] && echo "  $f EXISTS"
done
echo "== same check on 6.6 (known good)"
for f in unistd_32.h unistd_x32.h unistd_64.h; do
  p=/mnt/d/kernel-src/android15-6.6-src/arch/arm64/include/uapi/asm/$f
  [ -f "$p" ] && echo "  $f EXISTS"
done
