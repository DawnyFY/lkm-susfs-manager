#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# 开机完成：应用 sus_path / hide_modules 等规则（每次开机只执行一次）。
MODDIR=/data/adb/modules/susfs_allinone
. "$MODDIR/common.sh"

clear_stale_state_on_upgrade

_bc_ensure_pid_guard() {
    [ -f "$CONFIG/pid_guard.conf" ] || return 0
    [ "$(conf_get enabled "$CONFIG/pid_guard.conf" 2>/dev/null)" = "1" ] || return 0
    if [ -d /sys/module/generic_pid_guard ]; then
        rm -f "$STATE/pid_guard.loading" 2>/dev/null
        return 0
    fi
    _bc_kmi=""
    _bc_fk=$(cfg_get force_kmi "" 2>/dev/null)
    case "$_bc_fk" in *[!A-Za-z0-9._-]*) _bc_fk="" ;; esac
    if [ -n "$_bc_fk" ] && [ -s "$MODDIR/lib/pid_guard/$_bc_fk/generic_pid_guard.ko" ]; then
        _bc_kmi="$_bc_fk"
    fi
    [ -n "$_bc_kmi" ] || _bc_kmi=$(cat "$STATE/.kmi" 2>/dev/null)
    if [ -z "$_bc_kmi" ] && [ -f "$MODDIR/kmi.sh" ]; then
        . "$MODDIR/kmi.sh"
        _bc_rel=$(real_kernel_release 2>/dev/null)
        [ -n "$_bc_rel" ] || _bc_rel=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
        _bc_kmi=$(select_kmi "$_bc_rel" "$MODDIR" 2>/dev/null) || _bc_kmi=""
    fi
    sh "$MODDIR/pid_guard.sh" "${_bc_kmi:-unknown}" >/dev/null 2>&1
    _bc_pg_rc=$?
    if [ "$_bc_pg_rc" -eq 0 ] && [ -d /sys/module/generic_pid_guard ]; then
        rm -f "$STATE/pid_guard.loading" 2>/dev/null
    elif [ "$_bc_pg_rc" -ne 0 ]; then
        echo "[!] [$(now_stamp)] PID Guard 启动脚本返回非零状态: rc=$_bc_pg_rc（详见 load.log 与 state/pid_guard.status）" >> "$MODDIR/load.log" 2>/dev/null
    fi
}

if ! boot_gate_ok; then
    # 仅因 disable_autoload（auto_load=0）跳过 SUSFS 时，仍保留独立 PID Guard 的开机自动加载
    if [ -f "$MODDIR/disable_autoload" ] && [ ! -f "$MODDIR/disable" ] && [ ! -f "$MODDIR/remove" ] \
       && [ ! -f "$STATE/autoload_paused" ] && _cf_gate; then
        _bc_ensure_pid_guard
    fi
    clear_boot_guard_keep_pause
    exit 0
fi

# 应用规则前校验：文件被改过就不下发规则
_cf_gate || { clear_boot_guard_keep_pause; echo "=== [$(now_stamp)] boot-completed: 文件被修改，跳过应用 ===" >> "$MODDIR/apply.log" 2>/dev/null; exit 0; }

cfg_ensure
cfg_load
# 匿名安装统计：只申请一次，后台执行，不阻塞开机；开关关闭时不发请求
( AUTOLOAD=1 report_install >/dev/null 2>&1 & ) 2>/dev/null || true
# 配置不能改变模块路径与状态目录
MODDIR=/data/adb/modules/susfs_allinone
CONFIG=$MODDIR/config
STATE=$MODDIR/state

[ "${auto_load:-1}" = "1" ] || { _bc_ensure_pid_guard; clear_boot_guard_keep_pause; exit 0; }

# 设备已经跑到 boot-completed：上次“加载未完成”的守卫不能永久挡住自动加载。
# LKM 已就绪：清守卫/loading 后正常 apply。
# 未就绪且无 pstore 崩溃：清守卫，让本次 apply 重试一次自动加载；
# pstore 仍疑似本模块崩溃则保留暂停，等用户手动确认。
if [ -f "$STATE/autoload_paused" ] || [ -f "$(boot_guard_path)" ]; then
    if susfs_kernel_ready; then
        rm -f "$STATE/loading"
        clear_boot_guard
        echo "[i] 本次启动已完成，且 LKM 已就绪，清除旧守卫"
    elif pstore_crash_suspect; then
        echo "[!] pstore 仍疑似本模块崩溃，保留自动加载暂停"
    else
        clear_boot_guard
        rm -f "$STATE/loading"
        echo "[i] 本次启动已完成，清除旧守卫并重试一次自动加载"
    fi
fi

# 只执行一次应用；只有真正跑完（rc=0）才认为本次启动成功，清除守卫标记。
# 开机早期尚不存在的应用数据目录不会重试，需要时在 WebUI 手动「加载并应用」补一次。
dmesg_crash_capture >/dev/null 2>&1 || true
AUTOLOAD=1 sh "$MODDIR/apply.sh"
rc=$?
case "$rc" in
    0) clear_boot_guard ;;
    5) echo "[!] 规则部分失败（rc=5），本 boot 已完成，详见 apply.log"
       clear_boot_guard ;;
esac
# 只有失败时自动上传日志；成功/跳过不上传。无独立开关，关闭匿名统计即无 token。
_ar=$(cat "$STATE/apply_result" 2>/dev/null)
case "$_ar" in
    success|skipped) ;;
    *) ( report_failure "apply_${_ar:-failed}" >/dev/null 2>&1 & ) 2>/dev/null || true ;;
esac
case "$rc" in
    0|5) printf '%s %s\n' "$(date '+%F %T' 2>/dev/null)" "$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)" > "$STATE/boot_stage_completed" 2>/dev/null ;;
esac

# KernelSU / APatch 跳过 service.sh，因此掉线看护必须在这里启动（0=关闭）
_bc_ensure_pid_guard
WD=$(cfg_get watchdog_minutes 0 2>/dev/null)
start_lkm_watchdog "$WD"

exit "$rc"
