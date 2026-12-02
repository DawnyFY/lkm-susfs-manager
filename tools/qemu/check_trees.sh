#!/bin/bash
for t in /root/kb/trees/f-android14-6.1 /root/kb/6.6 /root/kb/trees/x-android16-6.12 /root/kb/trees/x-android17-6.18; do
  printf "%-34s " "$t"
  for f in Module.symvers vmlinux .config arch/arm64/boot/Image; do
    [ -e "$t/$f" ] && printf "%s " "$(basename $f)"
  done
  echo
done
