#!/bin/bash
# 8 个 KMI 的属性层 QEMU 复现矩阵。
# 每个 KMI 用自己基线树的 Image 启动，加载该 KMI 的模块，开启 prop_spoof，
# 观察是否出现 CFI 失败/oops、记录数是否非零。
set -uo pipefail
REPO=/mnt/d/aimod/ksu-audit/release-repo
OUT=/root/kb/base/out
LOADER=${LOADER:-/root/kb/qemu-fix/loader}
RES=/root/kb/base/qemu-matrix
mkdir -p "$RES"

run_one() {
  KMI=$1; KDIR=$2
  KO="$OUT/$KMI/susfs_guard_lkm-$KMI.ko"
  [ -s "$KO" ] || { echo "[$KMI] missing ko"; return; }
  [ -s "$KDIR/arch/arm64/boot/Image" ] || { echo "[$KMI] missing Image"; return; }
  KDIR="$KDIR" MODULE_KO="$KO" LOADER="$LOADER" TIMEOUT=100 \
    bash "$REPO/tools/qemu/run_prop_repro.sh" > "$RES/$KMI.txt" 2>&1
  log=$(grep -o "/tmp/susfs-prop-repro/run\.[A-Za-z0-9]*" "$RES/$KMI.txt" | head -1)
  lr=$(grep -a "QEMU_TEST load_rc=" "$RES/$KMI.txt" | tail -1 | tr -d '\r')
  cf=$(grep -ac "CFI failure" "$log/serial.log" 2>/dev/null || echo 0)
  oops=$(grep -ac "Internal error\|Oops" "$log/serial.log" 2>/dev/null || echo 0)
  rec=$(grep -a "spoof_prop: applied" "$log/serial.log" 2>/dev/null | tail -1 | grep -o "[0-9]* record" | head -1)
  trig=$(grep -a "QEMU_TEST trigger returned" "$log/serial.log" 2>/dev/null | wc -l)
  printf "%-16s %-22s CFI=%s oops=%s applied=%-10s trigger_ok=%s\n" \
     "$KMI" "${lr:-no-load-line}" "$cf" "$oops" "${rec:-none}" "$trig"
}

run_one android12-5.10  /root/kb/trees/f-android12-5.10
run_one android13-5.10  /root/kb/trees/f-android13-5.10
run_one android13-5.15  /root/kb/trees/f-android13-5.15
run_one android14-5.15  /root/kb/trees/f-android14-5.15
run_one android14-6.1   /root/kb/trees/f-android14-6.1
run_one android15-6.6   /root/kb/6.6
run_one android16-6.12  /root/kb/trees/x-android16-6.12
run_one android17-6.18  /root/kb/trees/x-android17-6.18
