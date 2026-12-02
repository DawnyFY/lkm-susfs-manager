#!/bin/bash
D=$(ls -dt /tmp/fork-vm4k/build-android15-6.6.* | head -1)
echo "dir=$D"
for f in "$D/input/susfs_guard_lkm.ko" "$D/normalized.ko" "$D/stripped.ko"; do
  if [ -f "$f" ]; then
    printf "%-44s %8s  BTF=%s\n" "$(basename $(dirname $f))/$(basename $f)" "$(stat -c%s $f)" "$(aarch64-linux-gnu-readelf -SW $f | grep -c \.BTF)"
  fi
done
echo "=== prepare_ko.py 是否处理 BTF"
grep -n "BTF\|strip\|section" /mnt/d/aimod/ksu-audit/release-repo/tools/qemu/prepare_ko.py | head -10
