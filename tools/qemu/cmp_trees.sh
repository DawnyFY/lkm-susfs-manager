#!/bin/bash
for k in android15-6.6 android16-6.12 android17-6.18; do
  echo "== $k"
  tail -3 /mnt/d/kernel-src/$k-src/arch/arm64/include/uapi/asm/unistd.h 2>/dev/null
  head -4 /mnt/d/kernel-src/$k-src/Makefile 2>/dev/null | tr "\n" " "
  echo
done
