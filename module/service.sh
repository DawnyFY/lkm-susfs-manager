#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Magisk 兼容入口：Magisk 没有 boot-completed，规则在 service（late_start）阶段应用。
# KernelSU / APatch 仍走 boot-completed.sh，这里直接跳过，避免重复应用。
MODDIR=/data/adb/modules/susfs_allinone
. "$MODDIR/common.sh"
command -v clear_stale_state_on_upgrade >/dev/null 2>&1 && clear_stale_state_on_upgrade

_sv_ensure_pid_guard() {
    [ -f "$CONFIG/pid_guard.conf" ] || return 0
    [ "$(conf_get enabled "$CONFIG/pid_guard.conf" 2>/dev/null)" = "1" ] || return 0
    if [ -d /sys/module/generic_pid_guard ]; then
        rm -f "$STATE/pid_guard.loading" 2>/dev/null
        return 0
    fi
    _sv_kmi=""
    _sv_fk=$(cfg_get force_kmi "" 2>/dev/null)
    case "$_sv_fk" in *[!A-Za-z0-9._-]*) _sv_fk="" ;; esac
    if [ -n "$_sv_fk" ] && [ -s "$MODDIR/lib/pid_guard/$_sv_fk/generic_pid_guard.ko" ]; then
        _sv_kmi="$_sv_fk"
    fi
    [ -n "$_sv_kmi" ] || _sv_kmi=$(cat "$STATE/.kmi" 2>/dev/null)
    if [ -z "$_sv_kmi" ] && [ -f "$MODDIR/kmi.sh" ]; then
        . "$MODDIR/kmi.sh"
        _sv_rel=$(real_kernel_release 2>/dev/null)
        [ -n "$_sv_rel" ] || _sv_rel=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
        _sv_kmi=$(select_kmi "$_sv_rel" "$MODDIR" 2>/dev/null) || _sv_kmi=""
    fi
    sh "$MODDIR/pid_guard.sh" "${_sv_kmi:-unknown}" >/dev/null 2>&1
    _sv_pg_rc=$?
    if [ "$_sv_pg_rc" -eq 0 ] && [ -d /sys/module/generic_pid_guard ]; then
        rm -f "$STATE/pid_guard.loading" 2>/dev/null
    elif [ "$_sv_pg_rc" -ne 0 ]; then
        echo "[!] [$(now_stamp)] PID Guard 启动脚本返回非零状态: rc=$_sv_pg_rc（详见 load.log 与 state/pid_guard.status）" >> "$MODDIR/load.log" 2>/dev/null
    fi
}

if ! boot_gate_ok; then
    if [ -f "$MODDIR/disable_autoload" ] && [ ! -f "$MODDIR/disable" ] && [ ! -f "$MODDIR/remove" ] \
       && [ ! -f "$STATE/autoload_paused" ] && _cf_gate; then
        _sv_ensure_pid_guard
    fi
    exit 0
fi

# 应用规则前校验：文件被改过就不下发规则
_cf_gate || { echo "=== [$(now_stamp)] service: 文件被修改，跳过应用 ===" >> "$MODDIR/apply.log" 2>/dev/null; exit 0; }

case "$(root_family)" in
    KernelSU|APatch) exit 0 ;;
esac

cfg_ensure
cfg_load
command -v report_install >/dev/null 2>&1 && { ( AUTOLOAD=1 report_install >/dev/null 2>&1 & ) 2>/dev/null || true; }
MODDIR=/data/adb/modules/susfs_allinone
CONFIG=$MODDIR/config
STATE=$MODDIR/state
[ "${auto_load:-1}" = "1" ] || { _sv_ensure_pid_guard; exit 0; }

# 与 boot-completed 一致：只有应用真正跑完才清除开机守卫标记。
# 少了这一步，Magisk 下守卫永远不会清除，下一次开机会误判为“上次没启动成功”。
command -v dmesg_crash_capture >/dev/null 2>&1 && dmesg_crash_capture >/dev/null 2>&1 || true
AUTOLOAD=1 sh "$MODDIR/apply.sh"
rc=$?
case "$rc" in
    0) clear_boot_guard ;;
    5) echo "[!] 规则部分失败（rc=5），本 boot 已完成，详见 apply.log"
       clear_boot_guard ;;
esac
_ar=$(cat "$STATE/apply_result" 2>/dev/null)
case "${_ar:-}" in
    ""|success|skipped) ;;
    *) command -v report_failure >/dev/null 2>&1 && { ( report_failure "apply_$_ar" >/dev/null 2>&1 & ) 2>/dev/null || true; } ;;
esac
case "$rc" in
    0|5) printf '%s %s\n' "$(date '+%F %T' 2>/dev/null)" "$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)" > "$STATE/boot_stage_completed" 2>/dev/null ;;
esac
# LKM 掉线看护：系统 OOM 或别的工具 rmmod 后，按上次配置重载。
# 频率由 config.ini 的 watchdog_minutes 控制（0=关闭，默认 0，避免无谓唤醒）。
# 必须与 cfg_load 同一套解析：conf_get 是 grep|cut，不剥 CR 与行内注释、且取第一条，
# 于是 "5\r" / "5  # x" / 重复键都会让下面的数字判断把它当非法值 → 看护静默关闭。
WD=$(cfg_get watchdog_minutes 0 2>/dev/null)
_sv_ensure_pid_guard
start_lkm_watchdog "$WD"

exit "$rc"
