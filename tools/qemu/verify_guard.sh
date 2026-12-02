#!/bin/bash
for f in /tmp/fork-guard8/*.ko; do
  k=$(basename "$f" .ko | sed "s/susfs_guard_lkm-//")
  g=$(strings -a "$f" | grep -c "not implemented for 6.1")
  n=$(aarch64-linux-gnu-readelf -sW "$f" | awk '$7=="UND"{print $8}' | sort -u | wc -l)
  printf "  %-18s %8s bytes undef=%-4s guard=%s\n" "$k" "$(stat -c%s $f)" "$n" "$g"
done
