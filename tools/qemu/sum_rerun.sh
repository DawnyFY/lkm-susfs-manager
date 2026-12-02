#!/bin/bash
R=/tmp/qemu-rerun
echo "=== per KMI"
for K in android12-5.10 android13-5.10 android13-5.15 android14-5.15 android14-6.1 android15-6.6 android16-6.12 android17-6.18; do
  b=$R/base-$K.log; l=$R/bl-$K.log
  bp=$(grep -ac "^QEMU_TEST PASS " "$b" 2>/dev/null || echo 0); bf=$(grep -ac "^QEMU_TEST FAIL " "$b" 2>/dev/null || echo 0)
  lp=$(grep -ac "^QEMU_TEST PASS " "$l" 2>/dev/null || echo 0); lf=$(grep -ac "^QEMU_TEST FAIL " "$l" 2>/dev/null || echo 0)
  bv=$(grep -a "PASS:\|FAIL:" "$b" 2>/dev/null | tail -1); lv=$(grep -a "PASS:\|FAIL:" "$l" 2>/dev/null | tail -1)
  printf "  %-18s base %2s/%s | bl %2s/%s | %s\n" "$K" "$bp" "$bf" "$lp" "$lf" "$lv"
done
