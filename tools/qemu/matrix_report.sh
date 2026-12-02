#!/bin/bash
# 从串口日志解析 8 KMI 矩阵结果（加载码、内核版本、CFI/oops、属性改写记录数）。
set -uo pipefail
for f in /root/kb/base/qemu-matrix/*.txt; do
  k=$(basename "$f" .txt)
  log=$(grep -o "/tmp/susfs-prop-repro/run\.[A-Za-z0-9]*" "$f" | head -1)
  if [ -z "$log" ]; then echo "$k NO-RUN"; continue; fi
  s="$log/serial.log"
  ver=$(grep -a -m1 "Linux version" "$s" | sed -n "s/.*Linux version \([^ ]*\).*/\1/p")
  lr=$(grep -a "QEMU_TEST load_rc=" "$s" | grep -o "load_rc=[0-9-]*")
  cf=$(grep -ac "CFI failure" "$s")
  op=$(grep -ac "Internal error: Oops" "$s")
  ap=$(grep -a "spoof_prop: applied" "$s" | grep -o "[0-9]\+ record" | head -1)
  tg=$(grep -ac "trigger returned without crash" "$s")
  printf "%-16s %-46s %-10s CFI=%s oops=%s %-10s trig=%s\n" "$k" "${ver:-boot-fail}" "${lr:-none}" "$cf" "$op" "${ap:-none}" "$tg"
done
