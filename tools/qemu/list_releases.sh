#!/bin/bash
for d in /root/kb /root/kb/trees/* /root/qemu-kp/gkibuild /root/qemu-kp/src/gki-src/*; do
  r=$(cat "$d/include/config/kernel.release" 2>/dev/null)
  [ -n "$r" ] && printf "%-46s %s\n" "$d" "$r"
done | sort -k2
