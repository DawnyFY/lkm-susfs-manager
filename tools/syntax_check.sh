#!/bin/bash
cd /mnt/d/aimod/ksu-audit/release-repo || exit 1
for f in module/common.sh module/ctl.sh module/apply.sh module/load.sh; do
  if bash -n "$f"; then echo "OK $f"; else echo "FAIL $f"; fi
done
