#!/bin/bash
for t in /root/kb/trees/f-android14-6.1 /root/kb/6.6 /root/kb/trees/x-android16-6.12 /root/kb/trees/x-android17-6.18; do
  cc=$(grep -m1 -E "^CONFIG_CC_IS_(GCC|CLANG)=y" "$t/.config" | cut -d= -f1)
  ver=$(grep -m1 "^VERSION" "$t/Makefile" 2>/dev/null)
  printf "%-32s %s\n" "$t" "$cc"
done
