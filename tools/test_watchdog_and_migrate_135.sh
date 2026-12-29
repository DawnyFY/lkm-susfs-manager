#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# 离线回归：看护进程身份校验与生命周期、配置迁移失败保护、pid_guard 非零日志、load.sh kptr_restrict apd 回退
set -u
REPO="${1:-.}"
MOD="$REPO"
[ -f "$REPO/module/module.prop" ] && MOD="$REPO/module"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
M="$TMP/mod"
mkdir -p "$M/state" "$M/config"
sed "s#/data/adb/modules/susfs_allinone#$M#g" "$MOD/common.sh" > "$M/common.sh"
printf '%s\n' "auto_load=1" "watchdog_minutes=1" > "$M/config/config.ini"

fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }

# 1. start_lkm_watchdog 写入 pid:ticks 并防重复拉起，stop_lkm_watchdog 干净退出
MODDIR="$M" STATE="$M/state" sh -c '. "$MODDIR/common.sh"; start_lkm_watchdog 1'
sleep 0.2
wd_rec1=$(cat "$M/state/watchdog.pid" 2>/dev/null)
chk "watchdog.pid 格式为 pid:ticks" "$(printf '%s' "$wd_rec1" | grep -cE '^[0-9]+:[0-9]+$')" "1"
MODDIR="$M" STATE="$M/state" sh -c '. "$MODDIR/common.sh"; start_lkm_watchdog 1'
wd_rec2=$(cat "$M/state/watchdog.pid" 2>/dev/null)
chk "防重复启动保持同一 pid:ticks" "$wd_rec2" "$wd_rec1"

wd_pid=${wd_rec1%%:*}
chk "看护进程存活" "$(kill -0 "$wd_pid" 2>/dev/null && echo alive || echo dead)" "alive"

MODDIR="$M" STATE="$M/state" sh -c '. "$MODDIR/common.sh"; stop_lkm_watchdog'
sleep 0.3
chk "stop_lkm_watchdog 后进程已退出" "$(kill -0 "$wd_pid" 2>/dev/null && echo alive || echo dead)" "dead"
chk "stop_lkm_watchdog 已删除 watchdog.pid" "$([ -e "$M/state/watchdog.pid" ] && echo yes || echo no)" "no"

# 2. _wd_identity 拒绝非本模块 cmdline（防 PID 复用误杀）
sleep 30 &
other_pid=$!
printf '%s:12345\n' "$other_pid" > "$M/state/watchdog.pid"
MODDIR="$M" STATE="$M/state" sh -c '. "$MODDIR/common.sh"; stop_lkm_watchdog'
chk "stop_lkm_watchdog 不误杀其他进程" "$(kill -0 "$other_pid" 2>/dev/null && echo alive || echo dead)" "alive"
kill "$other_pid" 2>/dev/null || true
wait "$other_pid" 2>/dev/null || true

# 3. 静态回归
chk "common.sh _wd_identity 剥离 comm 后取第 20 列" "$(grep -c "sed 's/\^\.\*) //' \"/proc/\$1/stat\"" "$MOD/common.sh")" "1"
chk "uninstall.sh 卸载时停止看护进程" "$(grep -c 'stop_lkm_watchdog' "$MOD/uninstall.sh")" "1"
chk "customize.sh 核心配置迁移失败中止" "$(grep -c '_copy_cfg_req' "$MOD/customize.sh")" "5"
chk "customize.sh 可选 state 复制失败仅告警" "$(grep -c '保留运行状态失败' "$MOD/customize.sh")" "2"
chk "boot-completed.sh 记录 pid_guard 非零退出" "$(grep -c 'PID Guard 启动脚本返回非零状态' "$MOD/boot-completed.sh")" "1"
chk "service.sh 记录 pid_guard 非零退出" "$(grep -c 'PID Guard 启动脚本返回非零状态' "$MOD/service.sh")" "1"
chk "load.sh kptr_restrict 分支包含 apd 回退" "$(awk '/\*\"kptr_restrict\"\*/,/\;\;/' "$MOD/load.sh" | grep -c '/data/adb/ap/bin/apd')" "1"

[ "$fail" = 0 ] && echo "ALL PASS" || echo "HAS FAILURE"
exit "$fail"
