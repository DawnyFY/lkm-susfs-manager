#!/bin/bash
for t in /root/qemu-kp/gkibuild /root/kb/6.6; do
  echo "=== $t"
  echo -n "  LOCALVERSION: "; grep -m1 "^CONFIG_LOCALVERSION=" $t/.config 2>/dev/null
  echo -n "  release: "; cat $t/include/config/kernel.release 2>/dev/null
  echo -n "  CFI/LTO/SCS: "; grep -cE "^CONFIG_(CFI_CLANG|LTO_CLANG|SHADOW_CALL_STACK)=y" $t/.config 2>/dev/null
  echo -n "  4k pages: "; grep -m1 "^CONFIG_ARM64_4K_PAGES=" $t/.config 2>/dev/null
  echo -n "  preempt: "; grep -m1 "^CONFIG_PREEMPT" $t/.config 2>/dev/null
  echo -n "  modversions: "; grep -m1 "^CONFIG_MODVERSIONS=" $t/.config 2>/dev/null
done
