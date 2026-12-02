#!/bin/bash
set -u
SRC=/mnt/d/kernel-src/android17-6.18-src
pkill -f "fix_symlinks.sh /mnt/d/kernel-src/android17" 2>/dev/null
for f in syscall_64.tbl syscall_32.tbl; do
  T="$SRC/arch/arm64/tools/$f"
  if [ -f "$T" ] && [ ! -L "$T" ]; then
    c=$(head -c 80 "$T")
    case "$c" in ../../../scripts/syscall.tbl*) rm -f "$T"; ln -s ../../../scripts/syscall.tbl "$T"; echo "relinked $f";; esac
  fi
done
ls -l "$SRC/arch/arm64/tools/" | head -6
