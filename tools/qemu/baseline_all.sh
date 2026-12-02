#!/bin/bash
# 8 个 KMI 基线构建，并行池：默认 3 路 × 每路 -j10。
# 内存比 CPU 更紧（WSL 约 15GB），所以每启动一路先检查 MemAvailable，低于门限就等待。
set -uo pipefail
BASE=${BASE:-/root/kb/base}
JOBS=${JOBS:-10}
PAR=${PAR:-3}
MIN_MEM_MB=${MIN_MEM_MB:-3500}
mkdir -p "$BASE/logs"

run() { bash /mnt/d/aimod/ksu-audit/release-repo/tools/qemu/baseline_recipe.sh "$1" "/mnt/d/kernel-src/$2"; }

wait_mem() {
  while :; do
    avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
    [ "$avail" -ge "$MIN_MEM_MB" ] && return 0
    sleep 15
  done
}

pids=()
launch() {
  wait_mem
  run "$1" "$2" >> "$BASE/logs/$1.stdout" 2>&1 &
  pids+=($!)
  echo "[pool] $1 started (pid $!, avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)MB)"
}
reap() {
  while [ "$(jobs -rp | wc -l)" -ge "$PAR" ]; do sleep 10; done
}

launch android12-5.10  android12-5.10-src ; reap
launch android13-5.10  android13-5.10-src ; reap
launch android13-5.15  android13-5.15-src ; reap
launch android14-5.15  android14-5.15-src ; reap
launch android14-6.1   android14-6.1-src  ; reap
launch android15-6.6   android15-6.6-src  ; reap
launch android16-6.12  android16-6.12-src ; reap
launch android17-6.18  android17-6.18-src ; reap
wait
echo "=== baseline summary"
for d in "$BASE"/*/; do
  k=$(basename "$d"); [ "$k" = logs ] && continue; [ "$k" = out ] && continue
  printf '%-18s ' "$k"
  [ -s "$d/vmlinux" ] && printf 'vmlinux ' ; [ -s "$d/Module.symvers" ] && printf 'symvers ' ; [ -s "$d/arch/arm64/boot/Image" ] && printf 'Image '
  echo
done
