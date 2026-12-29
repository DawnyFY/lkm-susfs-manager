#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# 共享的 root 管理器与 ksu_susfs 路径检测。
# 兼容 KernelSU 官方版及 SukiSU / ReSukiSU / KernelSU Next 等分支，
# 也兼容 APatch 的二进制目录（模块安装仍以 KernelSU 系列为主）。

MODDIR=${MODDIR:-/data/adb/modules/susfs_allinone}
# CONFIG/STATE 只从 MODDIR 推导：不允许调用方用环境变量把它们指向模块外
CONFIG=$MODDIR/config
STATE=$MODDIR/state
_CF="$MODDIR/.cache.files"; _CFS="$STATE/.cache.idx"

lkm_present() {
    [ -e /proc/susfs_path ] || [ -d /sys/module/susfs_guard_lkm ] || [ -d /sys/module/susfs ]
}

# 内核侧 SUSFS 是否就绪：
#   lkm     —— 我们加载的 susfs_guard_lkm（有 /proc 或 sysfs 标记）
#   builtin —— 内核直接编入了 SUSFS（没有 LKM 标记，但 ksu_susfs 握手成功）
#   none    —— 两者都没有
# 结果缓存到 _SUSFS_KIND，避免重复执行二进制。
_susfs_detect() {
    [ -n "${_SUSFS_KIND:-}" ] && return 0
    if lkm_present; then
        _SUSFS_KIND=lkm
        return 0
    fi
    for _sd_b in "$(find_susfs_bin 2>/dev/null)" "$(find_susfs_backup 2>/dev/null)"; do
        [ -n "$_sd_b" ] && [ -x "$_sd_b" ] || continue
        # Native prctl backends need no fork proc nodes. Validate the handshake, not exit=0.
        _sd_ver=$("$_sd_b" show version 2>/dev/null) || continue
        printf '%s\n' "$_sd_ver" | grep -Eq '^v?[0-9]+\.[0-9]+\.[0-9]+([-.+_][A-Za-z0-9._+-]+)?$' || continue
        _sd_v=$("$_sd_b" show variant 2>/dev/null) || _sd_v=""
        _sd_f=$("$_sd_b" show enabled_features 2>/dev/null) || _sd_f=""
        case "$_sd_v" in GKI|NON-GKI|NON_GKI) ;;
            *) printf '%s\n' "$_sd_f" | grep -Eq '^CONFIG_KSU_SUSFS_[A-Z0-9_]+(=y)?$' || continue ;;
        esac
        _SUSFS_KIND=builtin
        return 0
    done
    _SUSFS_KIND=none
}

susfs_kernel_kind() {
    _susfs_detect
    printf '%s' "$_SUSFS_KIND"
}

susfs_kernel_ready() {
    _susfs_detect
    [ "$_SUSFS_KIND" != "none" ]
}


find_susfs_bin() {
    if [ -n "$SUSFS_BIN" ] && [ -x "$SUSFS_BIN" ]; then
        echo "$SUSFS_BIN"
        return 0
    fi
    for p in \
        /data/adb/ksu/bin/ksu_susfs \
        /data/adb/ap/bin/ksu_susfs \
        /data/adb/ksu/bin/susfs \
        /data/adb/ap/bin/susfs \
        /system/bin/ksu_susfs \
        /system/xbin/ksu_susfs; do
        [ -x "$p" ] && { echo "$p"; return 0; }
    done
    for p in /data/adb/modules/*/bin/ksu_susfs /data/adb/modules/*/system/bin/ksu_susfs; do
        [ -x "$p" ] && { echo "$p"; return 0; }
    done
    p=$(command -v ksu_susfs 2>/dev/null)
    [ -n "$p" ] && [ -x "$p" ] && { echo "$p"; return 0; }
    return 1
}

find_susfs_backup() {
    [ -x "$MODDIR/bin/ksu_susfs_good" ] && { echo "$MODDIR/bin/ksu_susfs_good"; return 0; }
    return 1
}

# 没有活动二进制时，把模块自带备份放进当前管理器的 bin 目录，兼容旧模块/其他工具。
ensure_susfs_bin() {
    # 不向管理器目录（/data/adb/ksu/bin 等）写任何文件：
    # 找不到可用二进制时直接用模块自带的备份，由 select_susfs_bin 负责本次运行。
    _bin=$(find_susfs_bin)
    [ -n "$_bin" ] && { echo "$_bin"; return 0; }
    find_susfs_backup
}

# 优先使用当前管理器自带的 ksu_susfs；它不能通信时回退到模块备份（不覆盖分支文件）。
# 管理器自带的 ksu_susfs 是否能真正执行（区分「架构不符」与「通信失败」）
susfs_bin_runnable() {
    _b=$1
    [ -n "$_b" ] && [ -x "$_b" ] || return 1
    _o=$("$_b" show version 2>&1)
    [ -n "$_o" ] || return 1
    case "$_o" in
        *"Exec format error"*|*"cannot execute"*|*"not found"*) return 1 ;;
    esac
    return 0
}

# 只挑路径、不执行二进制：status 这类只想知道「有没有」的场景用它，
# 避免每页首屏都 spawn 好几次 ksu_susfs（每次几十到几百毫秒）
# 时间戳：开机早期 RTC 还没同步时 date 会给出 1970-xx-xx，
# 日志里看着像坏数据。年份不可信时改用开机时长，仍能表达先后关系。
now_stamp() {
    _ns_year=$(date +%Y 2>/dev/null)
    case "$_ns_year" in
        20[2-9][0-9]|2[1-9][0-9][0-9]|3[0-9][0-9][0-9]) date '+%F %T' 2>/dev/null ;;
        *)
            _ns_up=$(cut -d' ' -f1 /proc/uptime 2>/dev/null | cut -d. -f1)
            case "$_ns_up" in
                ''|*[!0-9]*) date '+%F %T' 2>/dev/null ;;
                *) printf '开机+%ss（RTC 未同步）' "$_ns_up" ;;
            esac
            ;;
    esac
}

# 日志辅助函数：防掉电/panic 留下的 <NUL> 字节、PID 隔离临时文件防并发踩踏、按需裁剪
log_boot_tag() {
    _lbt=$(cut -c1-8 /proc/sys/kernel/random/boot_id 2>/dev/null)
    [ -n "$_lbt" ] && printf '%s' "$_lbt" || printf 'unknown'
}

log_read_clean() {
    _lrc_f=$1
    _lrc_n=${2:-}
    [ -f "$_lrc_f" ] || return 0
    case "$_lrc_n" in
        ''|*[!0-9]*) tr -d '\0' < "$_lrc_f" 2>/dev/null ;;
        *) tr -d '\0' < "$_lrc_f" 2>/dev/null | tail -n "$_lrc_n" ;;
    esac
}

log_trim_file() {
    _lt_f=$1
    _lt_max=${2:-65536}
    _lt_keep=${3:-250}
    [ -f "$_lt_f" ] || return 0
    _lt_sz=$(wc -c < "$_lt_f" 2>/dev/null | tr -d ' ')
    case "$_lt_sz" in ''|*[!0-9]*) return 0 ;; esac
    _lt_clean=$(tr -d '\0' < "$_lt_f" 2>/dev/null | wc -c | tr -d ' ')
    case "$_lt_clean" in ''|*[!0-9]*) _lt_clean=$_lt_sz ;; esac
    if [ "$_lt_sz" -gt "$_lt_max" ] || [ "$_lt_clean" -lt "$_lt_sz" ]; then
        _lt_tmp="$_lt_f.tmp.$$"
        if tr -d '\0' < "$_lt_f" 2>/dev/null | tail -n "$_lt_keep" > "$_lt_tmp" 2>/dev/null; then
            mv -f "$_lt_tmp" "$_lt_f" 2>/dev/null || rm -f "$_lt_tmp" 2>/dev/null
        else
            rm -f "$_lt_tmp" 2>/dev/null
        fi
    fi
    return 0
}

stats_log() {
    mkdir -p "$STATE" 2>/dev/null
    log_trim_file "$STATE/stats.log" 32768 150
    printf '[%s] %s\n' "$(now_stamp)" "$*" >> "$STATE/stats.log" 2>/dev/null
}

select_susfs_bin_fast() {
    _fb_active=$(find_susfs_bin)
    _fb_backup=$(find_susfs_backup)
    if [ -n "$_fb_active" ] && [ -x "$_fb_active" ]; then
        echo "$_fb_active"
        return 0
    fi
    if [ -n "$_fb_backup" ] && [ -x "$_fb_backup" ]; then
        echo "$_fb_backup"
        return 0
    fi
    [ -n "$_fb_active" ] && { echo "$_fb_active"; return 0; }
    [ -n "$_fb_backup" ] && { echo "$_fb_backup"; return 0; }
    return 1
}

# 检查 ksu_susfs 二进制是否包含新版本命令（如 set_sdcard_root_path）；同进程缓存避免重复 --help
_SBM_LAST_BIN=""
_SBM_LAST_RC=""
susfs_bin_is_modern() {
    _sbm_b=$1
    [ -n "$_sbm_b" ] && [ -x "$_sbm_b" ] || return 1
    if [ "$_sbm_b" = "$_SBM_LAST_BIN" ] && [ -n "$_SBM_LAST_RC" ]; then
        return "$_SBM_LAST_RC"
    fi
    _sbm_h=$("$_sbm_b" --help 2>&1 || "$_sbm_b" 2>&1 || true)
    _SBM_LAST_BIN=$_sbm_b
    case "$_sbm_h" in
        *set_sdcard_root_path*) _SBM_LAST_RC=0; return 0 ;;
    esac
    _SBM_LAST_RC=1
    return 1
}

select_susfs_bin() {
    _active=$(find_susfs_bin)
    _backup=$(find_susfs_backup)
    _susfs_detect
    if [ "$_SUSFS_KIND" != "none" ]; then
        if [ -n "$_active" ] && "$_active" show version >/dev/null 2>&1; then
            if [ -n "$_backup" ] && [ "$_backup" != "$_active" ] \
               && "$_backup" show version >/dev/null 2>&1 \
               && ! susfs_bin_is_modern "$_active" && susfs_bin_is_modern "$_backup"; then
                echo "$_backup"
                return 0
            fi
            echo "$_active"
            return 0
        fi
        if [ -n "$_backup" ] && "$_backup" show version >/dev/null 2>&1; then
            echo "$_backup"
            return 0
        fi
        [ -n "$_active" ] && { echo "$_active"; return 0; }
        [ -n "$_backup" ] && { echo "$_backup"; return 0; }
    else
        [ -n "$_active" ] && { echo "$_active"; return 0; }
        [ -n "$_backup" ] && { echo "$_backup"; return 0; }
    fi
    return 1
}

root_family() {
    # 目录可能残留（换过管理器），优先用运行时证据：Magisk 的 magiskd 常驻进程
    if command -v pidof >/dev/null 2>&1; then
        pidof magiskd >/dev/null 2>&1 && { echo "Magisk"; return 0; }
        pidof apd >/dev/null 2>&1 && { echo "APatch"; return 0; }
    fi
    if [ -d /data/adb/ksu ]; then
        echo "KernelSU"
    elif [ -d /data/adb/magisk ]; then
        echo "Magisk"
    elif [ -x /data/adb/ap/bin/apd ] || [ -x /data/adb/apd ]; then
        echo "APatch"
    else
        echo "Unknown"
    fi
}

# KernelPatch/APatch 内核存在时，kpimg 已经接管 SELinux 审计/策略面
# （avc_denied、slow_avc_audit、selinux_hide 等）。本模块与之语义重叠的功能
# 在共存时关闭，避免两边互相抵消。
#
# 判定只用强特征：残留的 /data/adb/ap 目录在换过管理器的设备上很常见，不能单独作为依据。
# 本机 root 由 KernelSU / Magisk 掌管时，apd 的进程或文件都只是换管理器后的残留。
# 实测：一加 Ace 5（KernelSU 3.3.1，root 明确是 KernelSU）被判成「APatch/KernelPatch 内核」，
# 于是 load 直接 exit 1（rc=1），WebUI 报「应用未完成」，SUSFS 规则一条都没下发。
other_root_manager_running() {
    if [ "${SUSFS_TEST_HOOK:-0}" = "1" ] && [ -n "${OTHER_MANAGER_RUNNING:-}" ]; then
        [ "$OTHER_MANAGER_RUNNING" = "1" ]
        return
    fi
    command -v pidof >/dev/null 2>&1 || return 1
    pidof ksud >/dev/null 2>&1 && return 0
    pidof magiskd >/dev/null 2>&1 && return 0
    return 1
}

kernelpatch_present() {
    _kp_dir=/data/adb/ap
    [ "${SUSFS_TEST_HOOK:-0}" = "1" ] && _kp_dir="${KERNELPATCH_MARKER_DIR:-/data/adb/ap}"
    if command -v pidof >/dev/null 2>&1; then
        if pidof apd >/dev/null 2>&1; then
            # 活着的 apd 也可能是残留守护进程：只有别的管理器不在跑时才算数。
            other_root_manager_running && return 1
            return 0
        fi
    fi
    # 文件级证据同样要先排除「别的管理器正在跑」，否则换过管理器的设备会误判。
    other_root_manager_running && return 1
    [ -x /data/adb/apd ] && return 0
    [ -x "$_kp_dir/bin/apd" ] && return 0
    # package_config 只是数据文件；换过管理器的设备可能残留，不能单独作为依据。
    return 1
}

# KernelPatch kernel runtime probe: read the kpimg boot banner from dmesg
# ("KernelPatch Version: d09"). The userspace marker only proves APatch exists,
# not that kpimg is injected; unreadable dmesg returns unknown (not 0/1).
kernelpatch_kernel_probe() {
    # 同一进程内缓存（status 会同时取 state 和 version）；跨进程用 boot_id 缓存文件，
    # 避免每次刷新 WebUI 都完整读一遍 dmesg。
    _kp_cache_dir=$STATE
    [ -n "$_kp_cache_dir" ] || _kp_cache_dir=$MODDIR/state
    _kp_cache=$_kp_cache_dir/kp_probe
    if [ "${SUSFS_TEST_HOOK:-0}" = "1" ] || [ -n "${KERNELPATCH_DMESG_FILE:-}" ]; then
        # 测试钩子每轮都重新读文件，不能被上一轮进程缓存/文件缓存挡住
        _kp_cache=""
        _KP_PROBE_DONE=0
    fi
    _kp_boot_file=${PROC_BOOT_ID_FILE:-}
    [ -n "$_kp_boot_file" ] || _kp_boot_file=/proc/sys/kernel/random/boot_id
    _kp_boot=$(cat "$_kp_boot_file" 2>/dev/null)
    if [ -n "$_kp_cache" ] && [ -n "$_kp_boot" ] && [ -r "$_kp_cache" ]; then
        _kp_cb=$(sed -n 's/^boot_id=//p' "$_kp_cache" 2>/dev/null)
        if [ "$_kp_cb" = "$_kp_boot" ]; then
            _kp_st=$(sed -n 's/^state=//p' "$_kp_cache" 2>/dev/null)
            _kp_ver=$(sed -n 's/^version=//p' "$_kp_cache" 2>/dev/null)
            # unknown 表示上次 dmesg 暂时不可读；不能把它缓存整个 boot，
            # 否则 dmesg 恢复后也不再重试。只信任确定性的 0/1。
            case "$_kp_st" in
                1|0)
                    _KP_PROBE_DONE=1; _KP_PROBE_STATE=$_kp_st; _KP_PROBE_VER=$_kp_ver
                    [ -n "$_kp_ver" ] && printf '%s\n' "$_kp_ver"
                    [ "$_kp_st" = "1" ] && return 0 || return 1
                    ;;
            esac
        fi
    fi
    if [ "${_KP_PROBE_DONE:-0}" = "1" ]; then
        [ -n "$_KP_PROBE_VER" ] && printf '%s\n' "$_KP_PROBE_VER"
        case "$_KP_PROBE_STATE" in 1) return 0 ;; 0) return 1 ;; esac
    fi
    _kp_ok=0
    if [ "${SUSFS_TEST_HOOK:-0}" = "1" ] && [ -n "${KERNELPATCH_DMESG_FILE:-}" ]; then
        if [ -r "$KERNELPATCH_DMESG_FILE" ] && _kp_log=$(cat "$KERNELPATCH_DMESG_FILE" 2>/dev/null); then
            _kp_ok=1
        fi
    elif _kp_log=$(dmesg 2>/dev/null); then
        _kp_ok=1
    fi
    _kp_st=unknown; _kp_ver=""
    if [ "$_kp_ok" = "1" ]; then
        if printf '%s\n' "$_kp_log" | grep -q 'KernelPatch'; then
            _kp_st=1
            _kp_ver=$(printf '%s\n' "$_kp_log" | sed -n 's/.*KernelPatch Version: *\([0-9A-Fa-fx._-]*\).*/\1/p' | head -1)
        else
            _kp_st=0
        fi
    fi
    _KP_PROBE_STATE=$_kp_st; _KP_PROBE_VER=$_kp_ver
    if [ "$_kp_st" = "1" ] || [ "$_kp_st" = "0" ]; then
        _KP_PROBE_DONE=1
        if [ -n "$_kp_cache" ]; then
            mkdir -p "$_kp_cache_dir" 2>/dev/null
            _kp_tmp="$_kp_cache.tmp.$$"
            if { printf 'boot_id=%s\n' "$_kp_boot"; printf 'state=%s\n' "$_kp_st"; printf 'version=%s\n' "$_kp_ver"; } > "$_kp_tmp" 2>/dev/null; then
                mv -f "$_kp_tmp" "$_kp_cache" 2>/dev/null || rm -f "$_kp_tmp" 2>/dev/null
            else
                rm -f "$_kp_tmp" 2>/dev/null
            fi
        fi
    else
        # 不缓存 unknown；下次调用重新探测
        _KP_PROBE_DONE=0
    fi
    [ -n "$_kp_ver" ] && printf '%s\n' "$_kp_ver"
    case "$_kp_st" in 1) return 0 ;; 0) return 1 ;; *) return 2 ;; esac
}

kernelpatch_kernel_state() {
    # 直接调用而不是 $(...)，避免测试钩子变量/缓存状态丢在子 shell 里
    kernelpatch_kernel_probe >/dev/null
    _kp_rc=$?
    case "$_kp_rc" in
        0) echo 1 ;;
        1) echo 0 ;;
        *) echo unknown ;;
    esac
}

kernelpatch_kernel_version() {
    kernelpatch_kernel_probe >/dev/null || true
    [ -n "${_KP_PROBE_VER:-}" ] && printf '%s\n' "$_KP_PROBE_VER"
}

# 共存模式下禁用的功能：avc_spoof（与 kpimg 的 SELinux hook 重叠）
coexist_disable_avc_spoof() {
    kernelpatch_present
}

# APatch/KernelPatch 共存时是否允许外挂 SUSFS LKM（默认不允许，需显式放行）
apatch_lkm_allowed() {
    [ -f "$CONFIG/allow_lkm_on_kernelpatch" ] && return 0
    return 1
}

# pstore/ramoops 目录（测试钩子只在 SUSFS_TEST_HOOK=1 时生效）
_pstore_dir() {
    if [ "${SUSFS_TEST_HOOK:-0}" = "1" ]; then
        printf '%s' "${PSTORE_DIR:-/sys/fs/pstore}"
    else
        printf '%s' /sys/fs/pstore
    fi
}

# pstore 内容指纹：文件名 + 大小 + mtime；用于"已确认"后避免重复告警
_pstore_fingerprint() {
    _pf_dir=$(_pstore_dir)
    [ -d "$_pf_dir" ] || return 1
    {
        for _pf in "$_pf_dir"/*; do
            [ -f "$_pf" ] || continue
            printf '%s %s %s
' "$_pf" "$(stat -c %s "$_pf" 2>/dev/null)" "$(stat -c %Y "$_pf" 2>/dev/null)"
        done
    } | sha256sum 2>/dev/null | cut -d' ' -f1
}

# 用户已确认当前 pstore 记录（resume_autoload / ctl crash_ack 调用）
pstore_crash_ack() {
    _pa_fp=$(_pstore_fingerprint 2>/dev/null)
    [ -n "$_pa_fp" ] || return 1
    mkdir -p "$STATE" 2>/dev/null
    printf '%s\n' "$_pa_fp" > "$STATE/crash_ack" 2>/dev/null
}

# 崩溃归属只判定一次：none / mine / foreign / acked，避免 suspect 与 foreign 各扫一遍
# （旧实现 foreign 内部又调 suspect，12 MB 转储时 status 从 ~1.9 s 涨到 30 s+）
_PC_DONE=0
_PC_KIND=none
_PC_CULPRIT=""

_pstore_classify() {
    [ "$_PC_DONE" = "1" ] && return 0
    _PC_DONE=1
    _PC_KIND=none
    _PC_CULPRIT=""
    _pc_dir=$(_pstore_dir)
    [ -d "$_pc_dir" ] || return 0
    _pc_any=0
    for _pc_f in "$_pc_dir"/*; do
        [ -f "$_pc_f" ] && { _pc_any=1; break; }
    done
    [ "$_pc_any" = "1" ] || return 0
    _pc_fp=$(_pstore_fingerprint 2>/dev/null)
    if [ -n "$_pc_fp" ] && [ "$(cat "$STATE/crash_ack" 2>/dev/null)" = "$_pc_fp" ]; then
        _PC_KIND=acked
        return 0
    fi
    _pc_unparsed=0
    for _pc_f in "$_pc_dir"/*; do
        [ -f "$_pc_f" ] || continue
        # 读不到（权限/半写）：既不能算自己也别断言"没有崩溃" → unknown
        if [ ! -r "$_pc_f" ]; then
            _pc_unparsed=1
            continue
        fi
        _pc_ctx=$(pstore_fault_context "$_pc_f")
        # 读得到但没有崩溃关键词：就是干净的开机日志（Qualcomm 设备每次开机都有），
        # 不能算 unknown —— 否则这些设备的 crash_evidence 会永久显示异常（audit N1）
        [ -n "$_pc_ctx" ] || continue
        _pc_cul=$(printf '%s\n' "$_pc_ctx" | _pstore_culprit_from_text)
        # 只有故障现场的调用栈里出现本模块符号才算自己的
        if printf '%s\n' "$_pc_ctx" | grep -v "Modules linked in" | grep -qE "susfs_guard_lkm|susfs_allinone|generic_pid_guard"; then
            _PC_KIND=mine
            _PC_CULPRIT=$_pc_cul
            return 0
        fi
        # 别人的崩溃先记下，继续扫其它转储 —— 多份 dump 时"有自己的一份"优先于"有别人的"
        if [ -n "$_pc_cul" ] && [ "$_PC_KIND" = "none" ]; then
            _PC_KIND=foreign
            _PC_CULPRIT=$_pc_cul
        fi
    done
    # 有转储却完全解析不出触发行（格式不认识 / 被截断）：标 unknown，不暂停自动加载但可见
    [ "$_PC_KIND" = "none" ] && [ "$_pc_unparsed" = "1" ] && _PC_KIND=unknown
    return 0
}

# 是否「本模块」崩溃
pstore_crash_suspect() {
    _pstore_classify
    [ "$_PC_KIND" = "mine" ]
}

# 崩溃现场窗口：先扫尾部，没命中再放大窗口，最后才全文件（audit R2-2）
# 旧实现只看尾部 512 KB，panic 后若又有 700 KB 打印，触发行会被挤出窗口 → 崩溃循环保护失效。
pstore_fault_context() {
    _fc_f=$1
    [ -f "$_fc_f" ] || return 0
    _fc_hdr_pat="CFI failure|Unable to handle kernel|Internal error|Oops|BUG:"
    _fc_lead_pat="CFI failure|Unable to handle kernel|\[ cut here \]"
    _fc_panic_pat="Kernel panic"
    for _fc_win in 524288 4194304 0; do
        if [ "$_fc_win" = "0" ]; then
            _fc_line=$(tr -d '\0' < "$_fc_f" 2>/dev/null | grep -nE "$_fc_hdr_pat" 2>/dev/null | grep -v "Kernel panic" | tail -1 | cut -d: -f1)
            case "$_fc_line" in
                ''|*[!0-9]*)
                    _fc_line=$(tr -d '\0' < "$_fc_f" 2>/dev/null | grep -nE "$_fc_panic_pat" 2>/dev/null | tail -1 | cut -d: -f1)
                    ;;
                *)
                    if [ "$_fc_line" -gt 1 ]; then
                        _fc_lo=$((_fc_line - 12))
                        [ "$_fc_lo" -lt 1 ] && _fc_lo=1
                        _fc_rel=$(tr -d '\0' < "$_fc_f" 2>/dev/null | sed -n "${_fc_lo},${_fc_line}p" 2>/dev/null | grep -nE "$_fc_lead_pat" 2>/dev/null | grep -v "Kernel panic" | head -n 1 | cut -d: -f1)
                        case "$_fc_rel" in
                            ''|*[!0-9]*) ;;
                            *) _fc_line=$((_fc_lo + _fc_rel - 1)) ;;
                        esac
                    fi
                    ;;
            esac
            case "$_fc_line" in ''|*[!0-9]*) continue ;; esac
            tr -d '\0' < "$_fc_f" 2>/dev/null | tail -n +"$_fc_line" | head -n 120
        else
            _fc_line=$(tail -c "$_fc_win" "$_fc_f" 2>/dev/null | tr -d '\0' 2>/dev/null | grep -nE "$_fc_hdr_pat" 2>/dev/null | grep -v "Kernel panic" | tail -1 | cut -d: -f1)
            case "$_fc_line" in
                ''|*[!0-9]*)
                    _fc_line=$(tail -c "$_fc_win" "$_fc_f" 2>/dev/null | tr -d '\0' 2>/dev/null | grep -nE "$_fc_panic_pat" 2>/dev/null | tail -1 | cut -d: -f1)
                    ;;
                *)
                    if [ "$_fc_line" -gt 1 ]; then
                        _fc_lo=$((_fc_line - 12))
                        [ "$_fc_lo" -lt 1 ] && _fc_lo=1
                        _fc_rel=$(tail -c "$_fc_win" "$_fc_f" 2>/dev/null | tr -d '\0' 2>/dev/null | sed -n "${_fc_lo},${_fc_line}p" 2>/dev/null | grep -nE "$_fc_lead_pat" 2>/dev/null | grep -v "Kernel panic" | head -n 1 | cut -d: -f1)
                        case "$_fc_rel" in
                            ''|*[!0-9]*) ;;
                            *) _fc_line=$((_fc_lo + _fc_rel - 1)) ;;
                        esac
                    fi
                    ;;
            esac
            case "$_fc_line" in ''|*[!0-9]*) continue ;; esac
            tail -c "$_fc_win" "$_fc_f" 2>/dev/null | tr -d '\0' 2>/dev/null | tail -n +"$_fc_line" | head -n 120
        fi
        return 0
    done
    return 0
}

# 崩溃现场的出错函数：pc 行里的 "func+0x.. [module]" 取函数名；取不到则空
pstore_fault_culprit() {
    _fp_f=$1
    [ -f "$_fp_f" ] || return 0
    # 复用现场文本（同一套递增窗口），避免固定窗口漏判、也避免二次全文件扫描
    _fp_ctx=$(pstore_fault_context "$_fp_f")
    [ -n "$_fp_ctx" ] || return 0
    printf '%s\n' "$_fp_ctx" | _pstore_culprit_from_text
}

# 从现场文本里取 pc/lr 行的函数名（内部函数，供上面与 classify 共用）
_pstore_culprit_from_text() {
    _ct_line=$(grep -m1 -E " (pc|lr) *: " 2>/dev/null)
    [ -n "$_ct_line" ] || return 0
    _ct_line=${_ct_line#*: }
    _ct_line=${_ct_line%%+*}
    _ct_line=${_ct_line##* }
    [ -n "$_ct_line" ] || return 0
    printf '%s\n' "$_ct_line"
}

# 有转储但解析不出触发行（unknown）：返回 0 表示"不确定"
pstore_crash_unknown() {
    _pstore_classify
    [ "$_PC_KIND" = "unknown" ]
}

# 有内核崩溃但栈里没有本模块：输出出错函数名，否则空
pstore_crash_foreign() {
    _pstore_classify
    [ "$_PC_KIND" = "foreign" ] || return 0
    printf '%s\n' "$_PC_CULPRIT"
}

# 读取内核配置项（/proc/config.gz；测试钩子 CONFIG_GZ_FILE 只在 SUSFS_TEST_HOOK=1 时生效）
# 用法: kernel_config_get CONFIG_KSU  ->  y / n / 空（未知）
kernel_config_get() {
    _kc_key=$1
    [ -n "$_kc_key" ] || return 1
    if [ -z "${_KC_FILE+x}" ]; then
        _kc_src=/proc/config.gz
        if [ "${SUSFS_TEST_HOOK:-0}" = "1" ] && [ -n "${CONFIG_GZ_FILE:-}" ]; then
            _kc_src="$CONFIG_GZ_FILE"
        fi
        _KC_FILE=""
        _kc_cached="$STATE/.kernel_config"
        _kc_cache_bid="$STATE/.kernel_config.bid"
        _kc_bid_file=${PROC_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}
        _kc_bid=$(cat "$_kc_bid_file" 2>/dev/null)
        if [ "${SUSFS_TEST_HOOK:-0}" != "1" ] && [ -s "$_kc_cached" ] && [ -n "$_kc_bid" ] && [ "$(cat "$_kc_cache_bid" 2>/dev/null)" = "$_kc_bid" ]; then
            _KC_FILE="$_kc_cached"
        fi
        if [ -z "$_KC_FILE" ] && [ -r "$_kc_src" ] && command -v zcat >/dev/null 2>&1; then
            mkdir -p "$STATE" 2>/dev/null
            _kc_tmp="$STATE/.kernel_config.$$"
            if zcat "$_kc_src" > "$_kc_tmp" 2>/dev/null && [ -s "$_kc_tmp" ]; then
                mv -f "$_kc_tmp" "$STATE/.kernel_config" 2>/dev/null
                [ -n "$_kc_bid" ] && printf '%s\n' "$_kc_bid" > "$_kc_cache_bid" 2>/dev/null
                _KC_FILE="$STATE/.kernel_config"
            else
                rm -f "$_kc_tmp" 2>/dev/null
            fi
        fi
    fi
    # 三态：读不到配置 -> unknown；能读到但没这个键 -> absent；显式 not set -> n
    [ -n "$_KC_FILE" ] && [ -r "$_KC_FILE" ] || { printf 'unknown'; return 0; }
    _kc_hit=$(grep -E "^$_kc_key=" "$_KC_FILE" 2>/dev/null | tail -1)
    if [ -n "$_kc_hit" ]; then
        printf '%s' "${_kc_hit#*=}"
        return 0
    fi
    if grep -qE "^# $_kc_key is not set$" "$_KC_FILE" 2>/dev/null; then
        printf 'n'
        return 0
    fi
    if grep -qE "^# $_kc_key" "$_KC_FILE" 2>/dev/null; then
        printf 'n'
        return 0
    fi
    printf 'absent'
    return 0
}

# insmod 前的内核限制预检：返回 0=可继续；否则把原因打到 stdout
kernel_load_preflight() {
    _klp_msd_file=/proc/sys/kernel/modules_disabled
    _klp_gz=/proc/config.gz
    if [ "${SUSFS_TEST_HOOK:-0}" = "1" ]; then
        [ -n "${MODULES_DISABLED_FILE:-}" ] && _klp_msd_file="$MODULES_DISABLED_FILE"
        [ -n "${CONFIG_GZ_FILE:-}" ] && _klp_gz="$CONFIG_GZ_FILE"
    fi
    _klp_msd=$(cat "$_klp_msd_file" 2>/dev/null)
    if [ "$_klp_msd" = "1" ]; then
        printf '%s' "内核已禁止模块加载（modules_disabled=1），请使用内置 SUSFS 的内核"
        return 1
    fi
    if [ -r "$_klp_gz" ] && command -v zcat >/dev/null 2>&1; then
        _klp_cfg=$(zcat "$_klp_gz" 2>/dev/null)
        if [ -n "$_klp_cfg" ]; then
            case "$_klp_cfg" in
                *CONFIG_MODULES=y*) : ;;
                *"# CONFIG_MODULES is not set"*|*CONFIG_MODULES=n*)
                    printf '%s' "内核显式未编译 CONFIG_MODULES，无法加载 SUSFS LKM"; return 1
                    ;;
                *) : ;;  # 配置缺键/被截断/非本内核：状态未知，交给实际 loader
            esac
            # MODULE_SIG_FORCE 是否真的拒载取决于管理器/内核实现，预检无法判断，
            # 不在这里硬拒绝；由 loader 的实际返回值和 boot guard 处理。
            # 但据服务器日志，5.15.194 等内核上的失败正是 errno 61（验签失败），
            # 所以这里给出明确预告，避免日志里只剩「加载内核失败」。
            case "$_klp_cfg" in
                *CONFIG_MODULE_SIG_FORCE=y*)
                    echo "[!] 该内核开启了强制模块签名（CONFIG_MODULE_SIG_FORCE=y）"
                    echo "    未签名的 SUSFS LKM 大概率加载失败（表现多为 errno 61 或 1）"
                    echo "    若失败，只能改用内核内置 SUSFS 的内核，或在自编内核里关掉该选项"
                    ;;
            esac
        fi
    fi
    return 0
}

# APatch 的 SUSFS 依赖内核侧支持，失败原因与 KSU / Magisk 不同：描述里直接写清楚
susfs_hint() {
    case "$(root_family)" in
        APatch)
            case "$1" in
                missing) printf '%s' "APatch: 未找到 SUSFS 接口（内核需集成 SUSFS 或允许加载 SUSFS LKM）" ;;
                comm) printf '%s' "APatch: SUSFS 接口无响应（内核 SUSFS 版本可能不匹配）" ;;
                insmod) printf '%s' "APatch: LKM 加载失败（内核可能禁止 insmod 或符号不匹配）" ;;
                *) printf '%s' "APatch: SUSFS 不可用" ;;
            esac
            ;;
        *)
            case "$1" in
                missing) printf '%s' "ksu_susfs 缺失" ;;
                comm) printf '%s' "ksu_susfs 无法通信" ;;
                insmod) printf '%s' "LKM 加载失败，请查看日志" ;;
                *) printf '%s' "SUSFS 不可用" ;;
            esac
            ;;
    esac
}

# ---- 配置读取（config.ini，纯数据，不 source）----
# 配置不再是 shell 脚本：只按 KEY=VALUE 解析，值永远不会被执行。
# 制表符常量：供 cfg_get 去尾随空白用，模块级只算一次
_CFG_TAB=$(printf '\t')
_CFG_CR=$(printf '\r')

# 读单个键（$1=键，$2=默认值）
cfg_get() {
    _k=$1; _d=${2:-}
    _f="$CONFIG/config.ini"
    [ -f "$_f" ] || { printf '%s' "$_d"; return 0; }
    # 纯 shell 读取：原来 grep|tail|cut 加一次 sed，四次进程启动
    _v=""
    while IFS= read -r _line || [ -n "$_line" ]; do
        case "$_line" in
            "$_k="*) _v=${_line#*=} ;;
        esac
    done < "$_f"
    # 去掉行内注释与尾随空白（空格 / TAB / CR）；有界循环 + 变化检测，避免空模式死循环。
    # 只剥「空白 + #」：uname 版本串本身就长这样（"#1 SMP PREEMPT"），按第一个 # 切会把值切空。
    # 空格与 TAB 必须同等对待：cfg_load 用 sed 剥 [[:space:]]#，而这里曾只认空格，
    # 同一个 "1<TAB># c" 会被 cfg_get 读成 "1<TAB># c"、被 cfg_load 读成 "1"（audit）。
    case "$_v" in
        *"#"*)
            _ov=""
            _oc=0
            while [ -n "$_v" ] && [ "$_oc" -lt 512 ]; do
                _oc=$((_oc + 1))
                _c=${_v%"${_v#?}"}
                _v=${_v#?}
                if [ "$_c" = " " ] || [ "$_c" = "$_CFG_TAB" ]; then
                    case "$_v" in
                        "#"*) break ;;
                    esac
                fi
                _ov="$_ov$_c"
            done
            _v=$_ov
            ;;
    esac
    _i=0
    while [ "$_i" -lt 16 ]; do
        _i=$((_i + 1))
        case "$_v" in
            *' ') _v=${_v% }; continue ;;
        esac
        if [ -n "$_CFG_TAB" ] && [ "${_v%"$_CFG_TAB"}" != "$_v" ]; then
            _v=${_v%"$_CFG_TAB"}; continue
        fi
        if [ -n "$_CFG_CR" ] && [ "${_v%"$_CFG_CR"}" != "$_v" ]; then
            _v=${_v%"$_CFG_CR"}; continue
        fi
        break
    done
    if [ -n "$_v" ]; then printf '%s' "$_v"; else printf '%s' "$_d"; fi
}

# 一次性把已知键读成同名 shell 变量（显式 case，不用 eval）
cfg_load() {
    _f="$CONFIG/config.ini"
    [ -f "$_f" ] || return 0
    # 一次 sed 去除行内注释/尾空白，避免每行 spawn 一个 sed（约 300ms）
    # 同样只剥「空白 + #」：否则 spoof_uname_version="#1 SMP PREEMPT" 会被切空（audit-legacy2 MAJ-2）
    _cfg_raw=$(sed 's/[[:space:]]#.*$//; s/[[:space:]]*$//' "$_f" 2>/dev/null)
    while IFS= read -r _line || [ -n "$_line" ]; do
        case "$_line" in
            ""|"#"*) continue ;;
        esac
        _k=${_line%%=*}
        _v=${_line#*=}
        case "$_k" in
            auto_load) auto_load=$_v ;;
            hide_sus_mnts) hide_sus_mnts=$_v ;;
            anonymous_stats) anonymous_stats=$_v ;;
            avc_spoof) avc_spoof=$_v ;;
            replace_rules) replace_rules=$_v ;;
            hide_ksu_loop) hide_ksu_loop=$_v ;;
            use_fork_lkm) use_fork_lkm=$_v ;;
            coexist_force_load) coexist_force_load=$_v ;;
            proc_view) proc_view=$_v ;;
            kernel_bl_hide) kernel_bl_hide=$_v ;;
            prop_spoof) prop_spoof=$_v ;;
            priority_uid_filter) priority_uid_filter=$_v ;;
            hidden_apps) hidden_apps=$_v ;;
            hide_revanced) hide_revanced=$_v ;;
            hide_custom_rom) hide_custom_rom=$_v ;;
            hide_compat_matrix) hide_compat_matrix=$_v ;;
            hide_gapps) hide_gapps=$_v ;;
            hide_dex2oat) hide_dex2oat=$_v ;;
            hide_scene) hide_scene=$_v ;;
            auto_try_umount) auto_try_umount=$_v ;;
            skip_legit_mounts) skip_legit_mounts=$_v ;;
            skip_detection_paths) skip_detection_paths=$_v ;;
            fake_cmdline) fake_cmdline=$_v ;;
            fake_cmdline_value) fake_cmdline_value=$_v ;;
            force_kmi) force_kmi=$_v ;;
            manager_name) manager_name=$_v ;;
            spoof_uname) spoof_uname=$_v ;;
            spoof_uname_release) spoof_uname_release=$_v ;;
            spoof_uname_version) spoof_uname_version=$_v ;;
            hide_vendor_sepolicy) hide_vendor_sepolicy=$_v ;;
            vold_isolation) vold_isolation=$_v ;;
            watchdog_minutes) watchdog_minutes=$_v ;;
            susfs_log) susfs_log=$_v ;;
            *) : ;;
        esac
    done <<EOF
$_cfg_raw
EOF
}

# 旧 config.sh → config.ini 迁移：只提取 KEY=VALUE 行，绝不 source
cfg_migrate() {
    [ -f "$CONFIG/config.ini" ] && return 0
    [ -f "$CONFIG/config.sh" ] || return 0
    _tmp="$CONFIG/config.ini.tmp"
    _dropped=0
    : > "$_tmp" 2>/dev/null || return 0
    while IFS= read -r _line || [ -n "$_line" ]; do
        case "$_line" in
            "") printf '\n' >> "$_tmp" ;;
            "#"*) printf '%s\n' "$_line" >> "$_tmp" ;;
            [A-Za-z_]*=*) printf '%s\n' "$_line" >> "$_tmp" ;;
            *) _dropped=$((_dropped + 1)) ;;
        esac
    done < "$CONFIG/config.sh"
    mv -f "$_tmp" "$CONFIG/config.ini" 2>/dev/null || return 0
    mv -f "$CONFIG/config.sh" "$CONFIG/config.sh.bak" 2>/dev/null
    echo "[i] 配置已迁移到 config.ini（旧文件保留为 config.sh.bak）"
    [ "$_dropped" -gt 0 ] && echo "[!] 迁移时丢弃 $_dropped 行非 KEY=VALUE 内容"
    return 0
}

_cf() {
    [ -f "$_CF" ] || return 2
    command -v sha256sum >/dev/null 2>&1 || return 2
    # 同一进程树已完成校验：直接跳过，避免每个启动阶段重复哈希 37MB 的 .ko
    if [ "${SUSFS_CF_OK:-0}" = "1" ]; then return 0; fi
    # 同一 boot 内、清单与发布文件都没变时复用上次结果
    if _cf_cache_ok; then return 0; fi
    # 清单与 meta 交叉校验：只换 .cache.files 不改 .cache.meta 会被发现
    if [ -f "$MODDIR/.cache.meta" ]; then
        _want=$(sed -n 's/^manifest_sha256=//p' "$MODDIR/.cache.meta" 2>/dev/null)
        if [ -n "$_want" ]; then
            _have=$(sha256sum "$_CF" 2>/dev/null | cut -d" " -f1)
            [ "$_want" = "$_have" ] || return 1
        fi
    fi
    _o=$(cd "$MODDIR" 2>/dev/null && sha256sum -c "$_CF" 2>&1) || {
        # toybox 对打不开的文件只打 perror，输出里没有 FAILED 行，改按 OK 行数比对
        _ok_n=$(printf '%s\n' "$_o" | awk '/: OK/{n++} END{print n+0}')
        _all_n=$(grep -c . "$_CF" 2>/dev/null)
        # empty manifest is abnormal: treat as modified (old package without manifest returns 2)
        if [ -z "$_all_n" ] || [ "$_all_n" -eq 0 ] 2>/dev/null; then
            echo "[!] manifest empty"
            return 1
        fi
        if [ "$_ok_n" -lt "$_all_n" ]; then
            echo "[!] $((_all_n - _ok_n)) 个文件与发布包不一致"
            printf '%s\n' "$_o" | grep -v ': OK' | head -3
            return 1
        fi
        return 3
    }
    _cf_cache_write
    return 0
}

# 校验缓存有效性：同一 boot + 清单 mtime 未变 + 清单内文件都比缓存旧
_cf_cache_ok() {
    _cok="$STATE/.cf.ok"
    [ -f "$_cok" ] || return 1
    _cok_bid=$(sed -n 's/^boot_id=//p' "$_cok" 2>/dev/null)
    _cok_mf=$(sed -n 's/^manifest_mtime=//p' "$_cok" 2>/dev/null)
    [ -n "$_cok_bid" ] && [ -n "$_cok_mf" ] || return 1
    [ "$_cok_bid" = "$(cat "${PROC_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}" 2>/dev/null)" ] || return 1
    _cok_now=$(stat -c %Y "$_CF" 2>/dev/null)
    [ -n "$_cok_now" ] && [ "$_cok_mf" = "$_cok_now" ] || return 1
    _cok_mt=$(stat -c %Y "$_cok" 2>/dev/null)
    [ -n "$_cok_mt" ] || return 1
    # 一次 stat 批量取 mtime/ctime，避免 30 个文件 × 2 次子进程（约 1.1s）
    _cok_list=$(awk -v d="$MODDIR/" '{print d $2}' "$_CF" 2>/dev/null)
    [ -n "$_cok_list" ] || return 1
    set -- $_cok_list
    _cok_out=$(stat -c '%Y:%Z:%n' "$@" 2>/dev/null) || return 1
    _cok_bad=0
    while IFS=: read -r _cok_fmt _cok_fct _cok_p; do
        [ -n "$_cok_p" ] || { _cok_bad=1; break; }
        [ -n "$_cok_fmt" ] && [ -n "$_cok_fct" ] || { _cok_bad=1; break; }
        [ "$_cok_fmt" -lt "$_cok_mt" ] || { _cok_bad=1; break; }
        # ctime 不能像 mtime 那样回拨；防「改文件后 touch -t 旧时间」绕过缓存
        [ "$_cok_fct" -lt "$_cok_mt" ] || { _cok_bad=1; break; }
    done <<EOF
$_cok_out
EOF
    [ "$_cok_bad" = 0 ] || return 1
    return 0
}

_cf_cache_write() {
    mkdir -p "$STATE" 2>/dev/null
    _cw_bid=$(cat "${PROC_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}" 2>/dev/null)
    _cw_mf=$(stat -c %Y "$_CF" 2>/dev/null)
    [ -n "$_cw_bid" ] && [ -n "$_cw_mf" ] || return 0
    {
        printf 'boot_id=%s\n' "$_cw_bid"
        printf 'manifest_mtime=%s\n' "$_cw_mf"
    } > "$STATE/.cf.ok.tmp" 2>/dev/null && mv -f "$STATE/.cf.ok.tmp" "$STATE/.cf.ok" 2>/dev/null
    return 0
}

# 启动链路闸门：文件被改就拒绝执行（旧包/工具异常不拦）
_cf_gate() {
    [ "${SUSFS_CF_OK:-0}" = "1" ] && return 0
    _cf 2>/dev/null; _r=$?
    case $_r in
        0|2|3) return 0 ;;
        *)
            echo "[!] 模块文件与发布包不一致，拒绝执行"
            echo "[!] 请从官方仓库重新下载安装"
            return 1
            ;;
    esac
}

_cf_run() {
    mkdir -p "$STATE" 2>/dev/null
    if [ "${SUSFS_CF_OK:-0}" = "1" ]; then printf ok > "$_CFS" 2>/dev/null; return 0; fi
    _cf; _r=$?
    case $_r in
        0) printf ok > "$_CFS" 2>/dev/null; return 0 ;;
        1) printf modified > "$_CFS" 2>/dev/null; return 1 ;;
        *) printf unknown > "$_CFS" 2>/dev/null; return 0 ;;
    esac
}

# 确保配置存在：迁移旧文件，或从模板生成默认值
cfg_ensure() {
    cfg_migrate
    [ -f "$CONFIG/config.ini" ] && return 0
    [ -f "$CONFIG/config.ini.default" ] && cp -f "$CONFIG/config.ini.default" "$CONFIG/config.ini" 2>/dev/null
    return 0
}

# ABI 匹配：LKM 已被内核接受并驻留，本身就是最直接的 ABI 证据
# （vermagic、符号解析都在 init_module 时被内核校验过）。
# builtin 没有模块可谈 → n/a；LKM 没加载 → unknown（没证据，不猜）。
abi_match_state() {
    case "${1:-}" in
        lkm) [ "${2:-0}" = "1" ] && printf 'ok' || printf 'unknown' ;;
        builtin) printf 'n/a' ;;
        *) printf 'n/a' ;;
    esac
}

# 效果验证：只认「模块自己报出的效果计数」，不拿配置/规则数冒充效果。
#   $1=SUSFS_KIND $2=pid_guard 已隐藏 $3=kernel_bl_hide_status $4=prop_spoof_status
effect_verified_state() {
    [ "${1:-}" = "none" ] && { printf 'n/a'; return 0; }
    _ev_pid=${2:-0}
    case "$_ev_pid" in ''|*[!0-9]*) _ev_pid=0 ;; esac
    [ "$_ev_pid" -gt 0 ] && { printf 'ok'; return 0; }
    case "${3:-}" in *enabled=1*) printf 'ok'; return 0 ;; esac
    case "${4:-}" in
        records=0|records=-*|""|unsupported) ;;
        records=[1-9]*) printf 'ok'; return 0 ;;
    esac
    printf 'not_tested'
}

# ---- BL 强制解锁标记（独立文件，通用配置写入器碰不到）----
bl_force_flag_path() { printf '%s' "$STATE/force_bl_unlocked"; }

cfg_force_bl() {
    _p="$STATE/force_bl_unlocked"
    if [ -f "$_p" ]; then
        _v=""
        read -r _v  2>/dev/null < "$_p"
        case "$_v" in
            0|1) printf '%s' "$_v"; return 0 ;;
        esac
    fi
    # 一次性迁移：1.2.0 早期把该值写在 config.ini 里，迁到独立文件后立刻删除，
    # 避免通过通用配置写入器绕过确认
    _old=$(cfg_get force_bl_unlocked "")
    case "$_old" in
        0|1)
            cfg_purge_reserved >/dev/null || return 1
            cat "$STATE/force_bl_unlocked"
            return 0
            ;;
    esac
    printf '0'
}

set_force_bl() {
    mkdir -p "$STATE" 2>/dev/null
    printf '%s\n' "$1" > "$STATE/force_bl_unlocked.tmp.$$" 2>/dev/null &&
        mv -f "$STATE/force_bl_unlocked.tmp.$$" "$(bl_force_flag_path)"
}

_cf_state() {
    [ -f "$_CFS" ] || { printf unknown; return 0; }
    _v=""
    read -r _v  2>/dev/null < "$_CFS"
    case "$_v" in ok|modified) printf '%s' "$_v" ;; *) printf unknown ;; esac
}

# 仅状态页调用；pm 在开机早期可能不可用，失败时回退到“KernelSU 系列”。
ksu_branch() {
    # 允许手动固定显示名（配置项 manager_name），用于包名相同无法区分的分支
    _mn=$(cfg_get manager_name)
    [ -n "$_mn" ] && { echo "$_mn"; return 0; }

    # 同一 boot 内管理器不会变；缓存 pm list 的结果，避免每次 status 都跑 pm（约 200ms）
    _mb_file=${PROC_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}
    _mb=$(cat "$_mb_file" 2>/dev/null)
    _mc="$STATE/.manager"
    if [ -n "$_mb" ] && [ -f "$_mc" ]; then
        _mc_bid=$(sed -n '1p' "$_mc" 2>/dev/null)
        _mc_name=$(sed -n '2p' "$_mc" 2>/dev/null)
        if [ "$_mc_bid" = "$_mb" ] && [ -n "$_mc_name" ]; then
            printf '%s\n' "$_mc_name"
            return 0
        fi
    fi

    _kr=Unknown
    if [ -d /data/adb/ksu ]; then
        _pkgs=$(pm list packages 2>/dev/null)
        case "$_pkgs" in
            *com.sukisu.ultra*) _kr=SukiSU ;;
            # BakaSU 沿用 ReSukiSU 的包名（com.resukisu.resukisu），仅凭包名无法区分
            *org.bakasu*) _kr=BakaSU ;;
            *com.resukisu*) _kr="ReSukiSU / BakaSU" ;;
            *com.rifsxd.ksunext*) _kr="KernelSU Next" ;;
            *me.weishu.kernelsu*) _kr=KernelSU ;;
            *) _kr="KernelSU 系列" ;;
        esac
    elif [ -d /data/adb/ap ]; then
        _kr=APatch
    elif [ -d /data/adb/magisk ]; then
        _kr=Magisk
    fi
    if [ -n "$_mb" ]; then
        mkdir -p "$STATE" 2>/dev/null
        _mc_tmp="$_mc.tmp.$$"
        if { printf '%s\n' "$_mb"; printf '%s\n' "$_kr"; } > "$_mc_tmp" 2>/dev/null; then
            mv -f "$_mc_tmp" "$_mc" 2>/dev/null || rm -f "$_mc_tmp" 2>/dev/null
        else
            rm -f "$_mc_tmp" 2>/dev/null
        fi
    fi
    echo "$_kr"
}

marker_paths() {
    echo /data/adb/ksu/susfs4ksu/logs/susfs_active
    echo /data/adb/ap/susfs4ksu/logs/susfs_active
    echo /data/adb/susfs4ksu/logs/susfs_active
}

marker_exists() {
    # 本模块自己的标记写在这里；旧版 susfs4ksu 的路径只作为兼容参考
    [ -f "$STATE/susfs_active" ] && return 0
    for _p in $(marker_paths); do
        [ -f "$_p" ] && return 0
    done
    return 1
}

touch_marker() {
    # 只在模块自己的 state 目录留标记，完全不触碰模块目录以外的路径
    mkdir -p "$STATE" 2>/dev/null
    : > "$STATE/susfs_active" 2>/dev/null
}

# 把 config/hide_modules.txt 里的模块名写回内核隐藏列表。
# LKM 每次重新加载都会清空内核侧列表，所以 load 之后要重新下发一次。
apply_hide_modules() {
    _hf="$CONFIG/hide_modules.txt"
    [ -f "$_hf" ] || return 0
    [ -e /proc/susfs_hide_modules ] || return 0
    while IFS= read -r _name || [ -n "$_name" ]; do
        _name=$(printf '%s' "$_name" | tr -d '\r')
        [ -n "$_name" ] || continue
        case "$_name" in '#'*) continue ;; esac
        # 内核协议是「一行一个名字」，含空白/控件的名字下发后会切成两条，直接拒绝
        case "$_name" in
            *[[:space:]]*) echo "[=] hide_module $_name (名字含空白，跳过)"; continue ;;
        esac
        if grep -qw -- "$_name" /proc/susfs_hide_modules 2>/dev/null; then
            echo "[=] hide_module $_name (已隐藏)"
            continue
        fi
        echo "add $_name" > /proc/susfs_hide_modules 2>/dev/null \
            && echo "[+] hide_module $_name" || echo "[=] hide_module $_name (失败)"
    done < "$_hf"
}

# 输出内核诊断信息（供 WebUI 与命令行排查用）
kmiinfo() {
    _rel=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
    echo "osrelease=$_rel"
    echo "proc_version=$(cat /proc/version 2>/dev/null)"
    . "$MODDIR/kmi.sh" 2>/dev/null
    echo "matched=$(select_kmi "$_rel" "$MODDIR" 2>/dev/null)"
    echo "packaged=$(list_kmis "$MODDIR" | tr '\n' ' ')"
    echo "guessed=$(guess_kmis "$_rel" "$MODDIR" | tr '\n' ' ')"
    if [ -r /proc/config.gz ]; then
        zcat /proc/config.gz 2>/dev/null | grep -E "^CONFIG_LOCALVERSION=|^CONFIG_MODVERSIONS=|^CONFIG_CFI_CLANG=" | sed "s/^/cfg_/"
    else
        echo "cfg_unavailable=/proc/config.gz 不存在"
    fi

    # 特性位 vs 实际命令能力：特性位可能谎报（见上游 #122）
    _b=$(select_susfs_bin 2>/dev/null)
    if [ -n "$_b" ]; then
        _f=$("$_b" show enabled_features 2>/dev/null)
        echo "--- capabilities ---"
        case "$_f" in
            *CONFIG_KSU_SUSFS_SUS_MOUNT*) echo "feature_sus_mount=1" ;;
            *) echo "feature_sus_mount=0" ;;
        esac
        case "$_f" in
            *CONFIG_KSU_SUSFS_TRY_UMOUNT*) echo "feature_try_umount=1" ;;
            *) echo "feature_try_umount=0" ;;
        esac
        # 实测结果只从 caps 缓存读，不再调用会改状态的命令
        _caps="$STATE/$CAPS_FILE_NAME"
        _ps=$(grep '^sus_mount=' "$_caps" 2>/dev/null | tail -1 | cut -d= -f2)
        _pt=$(grep '^try_umount=' "$_caps" 2>/dev/null | tail -1 | cut -d= -f2)
        _pss=$(grep '^sus_mount_src=' "$_caps" 2>/dev/null | tail -1 | cut -d= -f2)
        _pts=$(grep '^try_umount_src=' "$_caps" 2>/dev/null | tail -1 | cut -d= -f2)
        echo "recorded_sus_mount=${_ps:-unknown} (src=${_pss:-none})"
        echo "recorded_try_umount=${_pt:-unknown} (src=${_pts:-none})"
        case "$_f:${_ps:-}" in
            *CONFIG_KSU_SUSFS_SUS_MOUNT*:0) echo "verdict_sus_mount=特性位声称支持，但实测失败（见 issue #5）" ;;
            *CONFIG_KSU_SUSFS_SUS_MOUNT*:1) echo "verdict_sus_mount=特性位声明支持，实测状态见 recorded" ;;
            *) echo "verdict_sus_mount=内核未声明该特性" ;;
        esac
        case "$_f:${_pt:-}" in
            *CONFIG_KSU_SUSFS_TRY_UMOUNT*:0) echo "verdict_try_umount=特性位声称支持，但实测失败（见 issue #5）" ;;
            *CONFIG_KSU_SUSFS_TRY_UMOUNT*:1) echo "verdict_try_umount=特性位声明支持，实测状态见 recorded" ;;
            *) echo "verdict_try_umount=内核未声明该特性" ;;
        esac
    fi
}

# 伪装 uname 之前把真实内核信息落盘，供出错后还原与排查。
# 只在文件不存在时写入：冷启动后第一次调用拿到的必然是真实值。
save_real_uname() {
    _f="$STATE/real_uname.txt"
    # 不带 force 时只在首次记录；带 force 用于「确认未伪装」时刷新（内核升级后自愈）
    [ -f "$_f" ] && [ "$1" != "force" ] && return 0
    _r=$(uname -r 2>/dev/null)
    [ -n "$_r" ] || return 0
    _v=$(uname -v 2>/dev/null)
    mkdir -p "$STATE" 2>/dev/null
    {
        echo "# 真实内核信息（伪装生效前记录）"
        echo "release=$_r"
        echo "version=$_v"
        echo "saved_at=$(date '+%F %T' 2>/dev/null)"
    } > "$_f" 2>/dev/null && echo "[i] 已记录真实内核: $_r"
}

# 用记录的真实值还原 uname（伪装出问题时手动救命用）
restore_real_uname() {
    _f="$STATE/real_uname.txt"
    if [ ! -f "$_f" ]; then
        echo "[!] 没有 real_uname.txt，无法还原"
        return 1
    fi
    _r=$(grep '^release=' "$_f" | head -1 | cut -d= -f2-)
    _v=$(grep '^version=' "$_f" | head -1 | cut -d= -f2-)
    [ -n "$_r" ] || { echo "[!] 记录里没有 release"; return 1; }
    _b=$(select_susfs_bin) || return 1
    if "$_b" set_uname "$_r" "${_v:-default}" >/dev/null 2>&1; then
        _pvd=${PV_PARAM_DIR:-/sys/module/susfs_guard_lkm/parameters}
        if [ -e "$_pvd/proc_view" ]; then
            printf '0\n' > "$_pvd/proc_view" 2>/dev/null || true
            printf '\n' > "$_pvd/proc_view_release" 2>/dev/null || true
            printf '\n' > "$_pvd/proc_view_version" 2>/dev/null || true
        fi
        rm -f "$STATE/.uname_spoofed" 2>/dev/null
        echo "[i] 已还原为: $_r"
        return 0
    fi
    echo "[!] 还原失败"
    return 1
}
# ---- 启动守卫：防止错误 .ko 造成开机循环 ----
# 自动加载前先落标记；只有真正开机完成（boot-completed）才会清除该标记。
# 若上次加载后设备没能完成启动（panic/卡死），下次开机会发现标记仍在，
# 自动停止加载并等待用户确认，避免无限重启。

boot_guard_path() {
    echo "$STATE/boot_guard"
}

# 安装时生成的一次性设备密钥：只用于本地/服务端匿名标识，不打印明文。
install_key_file() { printf '%s' "$STATE/install_key"; }

ensure_install_key() {
    _ik_f=$(install_key_file)
    if [ -s "$_ik_f" ]; then
        _ik=$(cat "$_ik_f" 2>/dev/null)
        case "$_ik" in
            *[!0-9a-fA-F]*|'') ;;  # 非法内容重新生成
            *) [ "${#_ik}" -eq 64 ] && { chmod 700 "$STATE" 2>/dev/null; chmod 600 "$_ik_f" 2>/dev/null; return 0; } ;;
        esac
    fi
    mkdir -p "$STATE" 2>/dev/null
    chmod 700 "$STATE" 2>/dev/null
    _ik=""
    _ik_rnd="${INSTALL_KEY_RANDOM:-/dev/urandom}"
    if [ -r "$_ik_rnd" ]; then
        _ik=$(dd if="$_ik_rnd" bs=32 count=1 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n')
        [ "${#_ik}" -eq 64 ] || _ik=$(od -An -N32 -tx1 "$_ik_rnd" 2>/dev/null | tr -d ' \n')
    fi
    case "$_ik" in
        *[!0-9a-fA-F]*|'') _ik="" ;;
    esac
    [ "${#_ik}" -eq 64 ] || return 1
    # 全零同样不是有效随机源
    case "$_ik" in *[!0]*) ;; *) return 1 ;; esac
    ( umask 077; printf '%s\n' "$_ik" > "$_ik_f" ) 2>/dev/null || return 1
    chmod 700 "$STATE" 2>/dev/null
    chmod 600 "$_ik_f" 2>/dev/null
    return 0
}

# 对外只暴露哈希前缀，绝不把 install_key 打进日志/状态。
install_id() {
    ensure_install_key >/dev/null 2>&1 || { printf 'unknown'; return 1; }
    _id=$(sha256sum "$(install_key_file)" 2>/dev/null | cut -c1-16)
    [ -n "$_id" ] || { printf 'unknown\n'; return 1; }
    printf '%s\n' "$_id"
}

# ---- 匿名安装统计 ----
# 只发送 install_id + 版本号；服务端只记录这三项，不接收设备信息/日志/路径。
anonymous_stats_enabled() {
    [ "$(cfg_get anonymous_stats 1)" = "1" ]
}

stats_token_file() { printf '%s' "$STATE/server_token"; }

report_failure() {
    _rf_kind=${1:-failed}
    _rf_vc=$(grep '^versionCode=' "$MODDIR/module.prop" 2>/dev/null | tail -1 | cut -d= -f2)
    _rf_ver=$(grep '^version=' "$MODDIR/module.prop" 2>/dev/null | tail -1 | cut -d= -f2)
    # 版本下界而不是写死：换版本时不必改这里（服务端仍按当前版本校验）
    case "$_rf_vc" in ''|*[!0-9]*) return 0 ;; esac
    [ "$_rf_vc" -ge 19 ] || return 0
    _rf_boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
    _rf_sig="${_rf_boot:-boot}|${_rf_kind}|${_rf_vc}"
    _rf_log=$( { log_read_clean "$MODDIR/load.log" 120; log_read_clean "$MODDIR/apply.log" 160; } | head -c 48000 )
    [ -n "$_rf_log" ] || return 0

    # 先在手机本地留一份，服务端 7 天清理后仍可查。
    # 默认落模块私有 state/failures（0700 / 文件 0600），不再自动写共享存储：
    # /sdcard 是 FUSE，chmod 600 不生效，而这份快照含隐藏路径与模块挂载点。
    _rf_dir="${FAILURE_LOCAL_DIR:-$STATE/failures}"
    mkdir -p "$_rf_dir" 2>/dev/null && chmod 700 "$_rf_dir" 2>/dev/null
    [ -d "$_rf_dir" ] || _rf_dir=/data/local/tmp
    _rf_local_marker="$STATE/failure_saved"
    if ! grep -Fqx -- "$_rf_sig" "$_rf_local_marker" 2>/dev/null; then
        _rf_file="$_rf_dir/susfs_allinone-failure-$(date +%Y%m%d-%H%M%S 2>/dev/null)-${_rf_kind}.txt"
        {
            echo "LKM SUSFS管理器 失败日志快照"
            echo "WARNING: 含隐藏路径/模块挂载点；分享前检查，用完建议删除。"
            echo "time=$(date '+%F %T' 2>/dev/null)"
            echo "version=$_rf_ver version_code=$_rf_vc kind=$_rf_kind"
            echo "================================"
            printf '%s\n' "$_rf_log"
        } > "$_rf_file" 2>/dev/null && chmod 600 "$_rf_file" 2>/dev/null && {
            printf '%s\n' "$_rf_sig" >> "$_rf_local_marker" 2>/dev/null
            stats_log "failure snapshot: $_rf_file"
            # 仅保留最近 10 份本地失败快照，避免 state/failures 无限增长
            ls -1 "$_rf_dir"/susfs_allinone-failure-*.txt 2>/dev/null | sort \
                | awk '{a[NR]=$0} END{for(i=1;i<=NR-10;i++) print a[i]}' \
                | while IFS= read -r _rf_old; do rm -f "$_rf_old" 2>/dev/null; done
        }
    fi

    # 没有 token（匿名统计关闭）时只保留本地快照，不联网。
    [ -s "$(stats_token_file)" ] || return 0
    _rf_tok=$(grep '^token=' "$(stats_token_file)" 2>/dev/null | cut -d= -f2-)
    [ -n "$_rf_tok" ] || return 0
    _rf_marker="$STATE/failure_reported"
    grep -Fqx -- "$_rf_sig" "$_rf_marker" 2>/dev/null && return 0
    _rf_b64=$(printf '%s' "$_rf_log" | base64 2>/dev/null | tr -d '\n')
    [ -n "$_rf_b64" ] || return 0
    _rf_curl="${STATS_CURL:-/system/bin/curl}"
    [ -x "$_rf_curl" ] || _rf_curl=$(command -v curl 2>/dev/null)
    [ -x "$_rf_curl" ] || return 0
    _rf_url="${STATS_URL:-https://susfs.stdawns.top/api/v1/install}"
    _rf_url="${_rf_url%/install}/failure"
    _rf_body="{\"version\":\"$_rf_ver\",\"version_code\":$_rf_vc,\"kind\":\"$_rf_kind\",\"log_b64\":\"$_rf_b64\"}"
    # 这条网络到服务端的往返可能 >20s，重试一次再放弃（调用方都是后台子 shell）
    _rf_ok=0
    _rf_rc=0
    for _rf_try in 1 2; do
        _rf_rc=0
        if "$_rf_curl" -fsS --connect-timeout 10 --max-time 30 \
            -A "LKM-SUSFS/${_rf_ver:-unknown}" \
            -H "authorization: Bearer $_rf_tok" \
            -H 'content-type: application/json' -X POST --data "$_rf_body" "$_rf_url" >/dev/null 2>&1; then
            _rf_ok=1
            break
        else
            _rf_rc=$?
        fi
        [ "$_rf_try" = "1" ] && sleep 2
    done
    if [ "$_rf_ok" = "1" ]; then
        printf '%s\n' "$_rf_sig" >> "$_rf_marker" 2>/dev/null
        stats_log "failure report: uploaded kind=$_rf_kind try=$_rf_try"
    else
        stats_log "failure report: upload failed kind=$_rf_kind tries=$_rf_try rc=$_rf_rc"
    fi
}

report_install() {
    _st_f=$(stats_token_file)
    _st_vc=$(grep '^versionCode=' "$MODDIR/module.prop" 2>/dev/null | tail -1 | cut -d= -f2)
    _st_ver=$(grep '^version=' "$MODDIR/module.prop" 2>/dev/null | tail -1 | cut -d= -f2)
    [ -n "$_st_vc" ] || return 1
    if ! anonymous_stats_enabled; then
        rm -f "$_st_f" 2>/dev/null
        return 0
    fi
    if [ -s "$_st_f" ]; then
        _st_saved_vc=$(grep '^version_code=' "$_st_f" 2>/dev/null | cut -d= -f2)
        _st_saved_tk=$(grep '^token=' "$_st_f" 2>/dev/null | cut -d= -f2-)
        # token 180 天到期：用签发时刻的 epoch 判断（不解析 ISO 时间，toybox date 解析不可靠），
        # 剩不足 7 天就重签一次，否则到期后失败上报会永久 401
        _st_stale=0
        _st_se=$(grep '^saved_epoch=' "$_st_f" 2>/dev/null | cut -d= -f2)
        case "$_st_se" in ''|*[!0-9]*) _st_stale=1 ;; esac
        if [ "$_st_stale" = "0" ] && [ "$(( $(date +%s) - _st_se ))" -gt $((173 * 86400)) ]; then
            _st_stale=1
        fi
        [ "$_st_saved_vc" = "$_st_vc" ] && [ -n "$_st_saved_tk" ] && [ "$_st_stale" = "0" ] && return 0
    fi
    _st_id=$(install_id 2>/dev/null)
    case "$_st_id" in *[!0-9a-f]*) stats_log "stats: install_id unavailable"; return 1 ;; esac
    _st_curl="${STATS_CURL:-/system/bin/curl}"
    [ -x "$_st_curl" ] || _st_curl=$(command -v curl 2>/dev/null)
    [ -x "$_st_curl" ] || { stats_log "stats: curl unavailable"; return 1; }
    _st_url="${STATS_URL:-https://susfs.stdawns.top/api/v1/install}"
    _st_krel=$(real_kernel_release 2>/dev/null)
    [ -n "$_st_krel" ] || _st_krel=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
    _st_kver=$(sed -n 's/^Linux version [^ ]* //p' /proc/version 2>/dev/null)
    # JSON 字符串里只保留可打印字符：引号/反斜杠/控制字符会产出非法 JSON
    _st_krel=$(printf '%s' "$_st_krel" | tr -d '"\\' | tr -d '[:cntrl:]')
    _st_kver=$(printf '%s' "$_st_kver" | tr -d '"\\' | tr -d '[:cntrl:]')
    _st_body="{\"install_id\":\"$_st_id\",\"version\":\"$_st_ver\",\"version_code\":$_st_vc,\"kernel_release\":\"$_st_krel\",\"kernel_version\":\"$_st_kver\"}"
    # 首次请求可能超时（这条网络往返可达 25s），重试一次再放弃
    _st_resp=""
    _st_rc=0
    for _st_try in 1 2; do
        _st_rc=0
        _st_resp=$("$_st_curl" -fsS --connect-timeout 10 --max-time 30 \
            -A "LKM-SUSFS/${_st_ver:-unknown}" \
            -H 'content-type: application/json' -X POST --data "$_st_body" "$_st_url" 2>/dev/null) && break
        _st_rc=$?
        _st_resp=""
        if [ "$_st_try" = "1" ]; then
            if [ -z "${STATS_CURL:-}" ] && [ "${AUTOLOAD:-0}" = "1" ]; then
                sleep 12
            elif [ -n "${STATS_CURL:-}" ]; then
                sleep "${STATS_RETRY_DELAY:-1}"
            else
                sleep 2
            fi
        fi
    done
    if [ -z "$_st_resp" ]; then
        stats_log "stats: request failed tries=$_st_try rc=$_st_rc"
        return 1
    fi
    _st_token=$(printf '%s' "$_st_resp" | sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
    _st_exp=$(printf '%s' "$_st_resp" | sed -n 's/.*"expires_at"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
    case "$_st_token" in *[!A-Za-z0-9._-]*|'') stats_log "stats: invalid token"; return 1 ;; esac
    # 开关可能在请求在途时被关掉：此时不能再把 token 落盘，否则失败上报会继续
    if ! anonymous_stats_enabled; then
        stats_log "stats: switch turned off during request, token discarded"
        rm -f "$_st_f" 2>/dev/null
        return 0
    fi
    mkdir -p "$STATE" 2>/dev/null
    ( umask 077; {
        printf 'version_code=%s\n' "$_st_vc"
        printf 'version=%s\n' "$_st_ver"
        printf 'token=%s\n' "$_st_token"
        printf 'expires_at=%s\n' "$_st_exp"
        printf 'saved_at=%s\n' "$(date '+%F %T' 2>/dev/null)"
        printf 'saved_epoch=%s\n' "$(date +%s 2>/dev/null)"
    } > "$_st_f" ) 2>/dev/null || return 1
    chmod 600 "$_st_f" 2>/dev/null
    stats_log "stats: reported version_code=$_st_vc"
    return 0
}

# 版本升级（含 promote_pending_update.sh 保留 state/ 的就地升级）清理旧暂停状态。
# 只清“上次开机失败”的运行态，不动 config/、归属清单、real_uname。
clear_stale_state_on_upgrade() {
    _csu_cur=$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null | head -1)
    [ -n "$_csu_cur" ] || return 0
    _csu_file="$STATE/last_version"
    _csu_last=$(cat "$_csu_file" 2>/dev/null)
    if [ "$_csu_cur" != "$_csu_last" ]; then
        rm -f "$STATE/autoload_paused" "$STATE/fail_count" "$STATE/loading" "$(boot_guard_path)" 2>/dev/null
        echo "=== [$(now_stamp)] 版本 ${_csu_last:-首次安装} -> $_csu_cur：清理旧暂停/失败状态 ===" >> "$MODDIR/load.log" 2>/dev/null
        mkdir -p "$STATE" 2>/dev/null
        printf '%s\n' "$_csu_cur" > "$_csu_file" 2>/dev/null
    fi
    return 0
}
autoload_paused() {
    [ -f "$STATE/autoload_paused" ]
}

mark_boot_guard() {
    mkdir -p "$STATE" 2>/dev/null
    {
        echo "kmi=${1:-unknown}"
        echo "at=$(date '+%F %T' 2>/dev/null)"
    } > "$(boot_guard_path)" 2>/dev/null
}

# 只清启动守卫，不动 autoload_paused。用于「没有尝试加载/加载失败」的路径：
# 失败后由 pause_autoload 决定是否暂停，不能在这里把刚写的暂停标记清掉。
clear_boot_guard_keep_pause() {
    rm -f "$(boot_guard_path)" 2>/dev/null
}

clear_boot_guard() {
    clear_boot_guard_keep_pause
    rm -f "$STATE/autoload_paused" 2>/dev/null
}

# 自动加载前的检查：返回 0 表示可以继续，1 表示应暂停自动加载
boot_guard_should_pause() {
    if [ -f "$STATE/autoload_paused" ]; then
        echo "[!] 自动加载处于暂停状态（ctl.sh resume_autoload 恢复）"
        return 1
    fi
    [ -f "$(boot_guard_path)" ] || return 0
    mkdir -p "$STATE" 2>/dev/null
    date '+%F %T' > "$STATE/autoload_paused" 2>/dev/null
    echo "[!] 检测到上次加载后未能完成启动，已暂停自动加载"
    echo "[!] 确认内核可用后在 WebUI 点「恢复自动加载」，或执行 ctl.sh resume_autoload"
    return 1
}

pause_autoload() {
    mkdir -p "$STATE" 2>/dev/null
    date '+%F %T' > "$STATE/autoload_paused" 2>/dev/null
}

resume_autoload() {
    pstore_crash_ack 2>/dev/null || true
    clear_boot_guard
    rm -f "$STATE/fail_count" 2>/dev/null
    echo "[i] 已恢复自动加载（守卫标记已清除）"
}
# ---- 引导加载器（BL）锁状态检测 ----
# 未解锁：临时 root 场景，模块在 late-load 之后才运行，早期阶段功能不可靠
# 已解锁：永久 root，模块可在 post-fs-data 早期运行，可开放更多隐藏项
bootloader_state() {
    _vb=$(getprop ro.boot.verifiedbootstate 2>/dev/null)
    _lock=$(getprop ro.boot.flash.locked 2>/dev/null)
    _sb=$(getprop ro.secureboot.lockstate 2>/dev/null)
    case "$_vb" in
        orange|yellow) echo unlocked; return 0 ;;
    esac
    case "$_lock" in
        0) echo unlocked; return 0 ;;
        1) echo locked; return 0 ;;
    esac
    case "$_sb" in
        unlocked) echo unlocked; return 0 ;;
        locked) echo locked; return 0 ;;
    esac
    echo unknown
}

bl_unlocked() {
    # 伪回锁设备：属性被伪装成 locked，允许用户显式确认后覆盖
    [ "$(cfg_force_bl)" = "1" ] && return 0
    [ "$(bootloader_state)" = "unlocked" ]
}

# 开机脚本统一门禁：返回 0 表示应继续执行
boot_gate_ok() {
    [ -f "$MODDIR/disable" ] && return 1
    [ -f "$MODDIR/remove" ] && return 1
    [ -f "$MODDIR/disable_autoload" ] && return 1
    [ "$(getprop persist.sys.safemode)" = "1" ] && return 1
    [ "$(getprop ro.sys.safemode)" = "1" ] && return 1
    return 0
}
# 真实系统分区（根挂载为 /）不应加入卸载列表
is_legit_partition_mount() {
    _fs=$1; _root=$2
    case "$_fs" in
        erofs|ext4|f2fs|squashfs|vfat)
            [ "$_root" = "/" ] && return 0 ;;
    esac
    return 1
}

# ---- 挂载规则去重 ----
# 内核侧没有查询接口，也无法判断是否幂等；这里按「本次开机」在模块侧记账，
# 避免同一路径反复下发导致内核列表膨胀（重启后内核列表已清空，记录随之失效）。
_mount_dedup_prepare() {
    _hf=$1
    _hb="$_hf.boot"
    _bid=$(cat "${PROC_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}" 2>/dev/null)
    if [ -z "$_bid" ]; then
        # 读不到 boot_id：无法判断是否同一次开机，清空记录保证规则能下发（去重降级）
        : > "$_hf" 2>/dev/null
        return 0
    fi
    [ "$(cat "$_hb" 2>/dev/null)" = "$_bid" ] && return 0
    : > "$_hf" 2>/dev/null
    echo "$_bid" > "$_hb" 2>/dev/null
    return 0
}

# ---- 挂载前缀表（/proc/susfs_hide_mounts）----
# 上游 r18.5+ 把 add_sus_mount / add_try_umount 标为 deprecated，改用它：
#   add <前缀> / del <前缀> / set ... / reset / clear
# 当前 LKM 的容量是 64 个前缀。
HIDE_MOUNTS_NODE=${HIDE_MOUNTS_NODE:-/proc/susfs_hide_mounts}

hide_mounts_supported() {
    [ -e "$HIDE_MOUNTS_NODE" ] || [ -e "/proc/susfs_hide_mounts" ]
}

hide_mounts_write() {
    # $1 = add|del, $2 = 前缀
    _node=$HIDE_MOUNTS_NODE
    [ -e "$_node" ] || _node=/proc/susfs_hide_mounts
    [ -e "$_node" ] || return 1
    printf '%s %s\n' "$1" "$2" > "$_node" 2>/dev/null || return 1
    return 0
}

hide_mounts_add() { hide_mounts_write add "$1"; }

# 回读当前前缀表（节点可读），用于去重（兼容有无尾斜杠）
hide_mounts_has() {
    _hmh_node=$HIDE_MOUNTS_NODE
    [ -e "$_hmh_node" ] || _hmh_node=/proc/susfs_hide_mounts
    [ -e "$_hmh_node" ] || return 1
    _hmh_pref=$(sed -n 's/^#[[:space:]]*prefixes:[[:space:]]*//p; s/^prefixes:[[:space:]]*//p' "$_hmh_node" 2>/dev/null)
    [ -n "$_hmh_pref" ] || return 1
    _hmh_norm=$(_hm_norm "$1")
    case " $_hmh_pref " in
        *" $1 "*|*" $_hmh_norm "*) return 0 ;;
    esac
    return 1
}
hide_mounts_del() { hide_mounts_write del "$1"; }

# 本模块写入的前缀清单，用于 replace_rules=1 时只撤销自己加的部分
own_hide_mounts_file() { printf '%s' "$STATE/hide_mounts_added.txt"; }

# 上游默认前缀：撤销时绝不能删（reset 会回到它们）
HIDE_MOUNTS_DEFAULT_PREFIXES="/data/adb/ /data/local/tmp/"

_hm_norm() {
    case "$1" in
        */) printf '%s' "$1" ;;
        *) printf '%s/' "$1" ;;
    esac
}

record_own_hide_mount() {
    # 默认前缀保护：比较前归一化尾斜杠，/data/adb 与 /data/adb/ 等价
    _hm_n=$(_hm_norm "$1")
    case " $HIDE_MOUNTS_DEFAULT_PREFIXES " in
        *" $_hm_n "*) return 0 ;;
    esac
    grep -Fqx -- "$1" "$(own_hide_mounts_file)" 2>/dev/null && return 0
    mkdir -p "$STATE" 2>/dev/null
    printf '%s\n' "$1" >> "$(own_hide_mounts_file)" 2>/dev/null
}

clear_own_hide_mounts() {
    _hm_f=$(own_hide_mounts_file)
    [ -f "$_hm_f" ] || return 0
    _hm_pend=$STATE/.hm.pend; : > "$_hm_pend" 2>/dev/null
    while IFS= read -r _hm_p || [ -n "$_hm_p" ]; do
        [ -n "$_hm_p" ] || continue
        if hide_mounts_del "$_hm_p" >/dev/null 2>&1; then
            echo "[=] hide_mounts 撤销 $_hm_p"
        else
            printf '%s\n' "$_hm_p" >> "$_hm_pend" 2>/dev/null
        fi
    done < "$_hm_f"
    if [ -s "$_hm_pend" ]; then
        cp -f "$_hm_pend" "$_hm_f" 2>/dev/null
    else
        : > "$_hm_f" 2>/dev/null
    fi
    rm -f "$_hm_pend"
    return 0
}

# ---- mmap 隐藏（/proc/susfs_map，上游 r18.5+ #145）----
# 按 inode 隐藏进程 maps / smaps / map_files / pagemap 里的真实文件路径。
SUS_MAP_NODE=${SUS_MAP_NODE:-/proc/susfs_map}

sus_map_supported() {
    [ -e "$SUS_MAP_NODE" ] || [ -e "/proc/susfs_map" ]
}

sus_map_write() {
    # $1 = add|del|clear, $2 = 路径（clear 时忽略）
    _node=$SUS_MAP_NODE
    [ -e "$_node" ] || _node=/proc/susfs_map
    [ -e "$_node" ] || return 1
    case "$1" in
        clear) printf 'clear\n' > "$_node" 2>/dev/null || return 1 ;;
        *) [ -n "$2" ] || return 1
           printf '%s %s\n' "$1" "$2" > "$_node" 2>/dev/null || return 1 ;;
    esac
    return 0
}

sus_map_add() { sus_map_write add "$1"; }

# 按本次开机去重（内核 /proc/susfs_map 只回显 ino/dev，无法按路径回读）
sus_map_add_once() {
    _smu_hf="$STATE/sus_map_added.txt"
    _mount_dedup_prepare "$_smu_hf"
    grep -Fqx -- "$1" "$_smu_hf" 2>/dev/null && return 2
    sus_map_add "$1" || return 1
    printf '%s\n' "$1" >> "$_smu_hf" 2>/dev/null
    return 0
}
sus_map_del() { sus_map_write del "$1"; }

own_sus_map_file() { printf '%s' "$STATE/sus_map_added.txt"; }

record_own_sus_map() {
    _sm_f=$(own_sus_map_file)
    mkdir -p "$STATE" 2>/dev/null
    grep -Fqx -- "$1" "$_sm_f" 2>/dev/null && return 0
    printf '%s\n' "$1" >> "$_sm_f" 2>/dev/null
}

clear_own_sus_map() {
    _sm_f=$(own_sus_map_file)
    [ -f "$_sm_f" ] || return 0
    _sm_pend=$STATE/.sm.pend; : > "$_sm_pend" 2>/dev/null
    while IFS= read -r _sm_p || [ -n "$_sm_p" ]; do
        [ -n "$_sm_p" ] || continue
        if sus_map_del "$_sm_p" >/dev/null 2>&1; then
            echo "[=] sus_map 撤销 $_sm_p"
        else
            printf '%s\n' "$_sm_p" >> "$_sm_pend" 2>/dev/null
        fi
    done < "$_sm_f"
    if [ -s "$_sm_pend" ]; then
        cp -f "$_sm_pend" "$_sm_f" 2>/dev/null
    else
        : > "$_sm_f" 2>/dev/null
    fi
    rm -f "$_sm_pend"
    return 0
}

# 返回 0=本次已添加，2=之前已添加过（跳过），1=添加失败
sus_mount_add_once() {
    _smo_p=$1
    _smo_hf="$STATE/sus_mount_added.txt"
    _mount_dedup_prepare "$_smo_hf"
    grep -Fqx -- "$_smo_p" "$_smo_hf" 2>/dev/null && return 2
    "$BIN" add_sus_mount "$_smo_p" >/dev/null 2>&1 || return 1
    printf '%s\n' "$_smo_p" >> "$_smo_hf" 2>/dev/null
    return 0
}

try_umount_add_once() {
    _tu_p=$1
    _tu_hf="$STATE/try_umount_added.txt"
    _mount_dedup_prepare "$_tu_hf"
    grep -Fqx -- "$_tu_p" "$_tu_hf" 2>/dev/null && return 2
    "$BIN" add_try_umount "$_tu_p" 1 >/dev/null 2>&1 || return 1
    printf '%s\n' "$_tu_p" >> "$_tu_hf" 2>/dev/null
    return 0
}

# ---- 运行时锁与耗时判断 ----
# mkdir 是原子的：用它做简单互斥，避免开机 apply 与 WebUI apply 同时写规则
# 系统 App 的安装目录：隐藏它会让 PackageManager 的 sourceDir 指向不存在的文件，
# 第三方检测器交叉核对会判定「安装记录与 APK 不符」（实测发现：/product/priv-app/GmsCore）。
# 只拦「根目录 + 一级包名」这一层；包内更深路径不参与 sourceDir 核对，不在拦截范围。
is_app_install_dir() {
    for _aid_root in /system/app /system/priv-app \
                     /system_ext/app /system_ext/priv-app \
                     /product/app /product/priv-app \
                     /vendor/app /odm/app /oem/app; do
        case "$1" in
            "$_aid_root"/*)
                _aid_rest=${1#"$_aid_root"/}
                case "$_aid_rest" in
                    ''|*/*) return 1 ;;
                    *) return 0 ;;
                esac
                ;;
        esac
    done
    return 1
}

# 虚拟/临时文件系统下的路径不适合做 sus_path 规则：
#   /sys/fs/cgroup/apps/uid_XXXX 这类目录随进程生灭，加进去必然失败；
#   /dev/cpuset、/proc、/sys/fs/bpf 同理。
# 以前这些失败会被计入「规则下发失败」，把每次 apply 的结果从 success 降成 partial —— 实际是噪音。
is_ephemeral_path() {
    case "$1" in
        /sys/fs/cgroup|/sys/fs/cgroup/*) return 0 ;;
        /dev/cpuset|/dev/cpuset/*) return 0 ;;
        /dev/memcg|/dev/memcg/*) return 0 ;;
        /dev/blkio|/dev/blkio/*) return 0 ;;
        /sys/fs/bpf|/sys/fs/bpf/*) return 0 ;;
        /proc|/proc/*) return 0 ;;
    esac
    return 1
}

lock_acquire() {
    # 锁协议：所有「判定 + 建锁」都在二级目录锁（mutex）内完成。
    # 只在主锁目录上做 rm+mkdir 有竞态：两个进程同时判定过期，后者会删掉前者刚建的锁重建，
    # 实测 8 并发时出现 2-3 个进程同时持有。
    #
    # 参数：$1 锁目录  $2 TTL（秒，超过则视为陈旧）  $3 最多等多少个 50ms 刻度（默认 40 ≈ 2s）
    # 整个「抢 mutex → 判定主锁 → 建主锁」都放在重试循环里：
    # 旧实现只重试 mutex，主锁被占时立刻返回失败，等于"等更久"根本没生效（audit-legacy m6）。
    _lk=$1; _ttl=${2:-180}; _waits=${3:-40}
    case "$_waits" in ''|*[!0-9]*) _waits=40 ;; esac
    [ "$_waits" -gt 0 ] || _waits=40

    mkdir -p "$STATE" 2>/dev/null
    _bid=""
    read -r _bid  2>/dev/null < "${PROC_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}"

    _mutex="$STATE/.lock.mutex"
    _i=0
    while [ "$_i" -lt "$_waits" ]; do
        _i=$((_i + 1))
        if mkdir "$_mutex" 2>/dev/null; then
            printf '%s\n' "$$" > "$_mutex/pid" 2>/dev/null

            _reclaim=0
            if [ -e "$_lk" ]; then
                _line=""
                read -r _line  2>/dev/null < "$_lk/pid"
                _lk_pid=${_line%% *}
                _lk_bid=${_line##* }
                case "$_lk_pid" in ''|*[!0-9]*) _lk_pid="" ;; esac
                # 持有者已不在
                if [ -n "$_lk_pid" ] && [ ! -d "/proc/$_lk_pid" ]; then
                    _reclaim=1
                fi
                # 跨 boot 的残留
                if [ "$_reclaim" = "0" ] && [ -n "$_lk_bid" ] && [ -n "$_bid" ] && [ "$_lk_bid" != "$_bid" ]; then
                    _reclaim=1
                fi
                # 超时回收：只允许「无法确认持有者存活」时按 TTL 回收。
                # 以前是无条件按 TTL 回收 —— 真机复现（小米 11U / 5.4）：持有者 pid 仍存活、
                # 锁龄刚过 TTL，另一个进程就把锁删掉抢走了，于是两个 apply 同时进临界区，
                # our_paths 清单与去重账本错乱。apply 本身可能跑超 TTL（规则多、慢设备）。
                # 存活但卡死的极端情形用 4×TTL 兜底，避免永久占锁。
                if [ "$_reclaim" = "0" ]; then
                    _now=$(date +%s 2>/dev/null)
                    _mt=$(stat -c %Y "$_lk" 2>/dev/null)
                    case "$_now$_mt" in
                        ''|*[!0-9]*) ;;
                        *)
                            _age=$((_now - _mt))
                            if [ -z "$_lk_pid" ]; then
                                [ "$_age" -gt "$_ttl" ] && _reclaim=1
                            else
                                [ "$_age" -gt $((_ttl * 4)) ] && _reclaim=1
                            fi
                            ;;
                    esac
                fi
                if [ "$_reclaim" = "1" ]; then
                    rm -rf "$_lk" 2>/dev/null
                fi
            fi

            if [ ! -e "$_lk" ] && mkdir "$_lk" 2>/dev/null; then
                printf '%s %s\n' "$$" "$_bid" > "$_lk/pid" 2>/dev/null
                # 二次确认自己确实是持有者：并发下 pid 文件可能被别的进程覆盖，
                # 此时应当放手重来而不是直接返回成功（否则两个进程同时进临界区）
                _own_check=""
                read -r _own_check _  2>/dev/null < "$_lk/pid"
                rm -rf "$_mutex" 2>/dev/null
                [ "$_own_check" = "$$" ] && return 0
            else
                rm -rf "$_mutex" 2>/dev/null
            fi
        else
            # mutex 被别人占着：按三条规则回收陈旧 mutex
            _mo=""
            read -r _mo  2>/dev/null < "$_mutex/pid"
            _mnow=$(date +%s 2>/dev/null)
            _mmt=$(stat -c %Y "$_mutex" 2>/dev/null)
            _mage=0
            case "$_mnow$_mmt" in
                ''|*[!0-9]*) ;;
                *) [ "$_mnow" -ge "$_mmt" ] && _mage=$((_mnow - _mmt)) ;;
            esac
            _mstale=0
            case "$_mo" in
                ''|*[!0-9]*) [ "$_mage" -ge 2 ] && _mstale=1 ;;
                *) [ -d "/proc/$_mo" ] || _mstale=1 ;;
            esac
            [ "$_mage" -ge 30 ] && _mstale=1
            [ "$_mstale" = "1" ] && rm -rf "$_mutex" 2>/dev/null
        fi
        sleep 0.05 2>/dev/null || sleep 1
    done
    return 1
}

lock_release() {
    # 只释放自己持有的锁
    if [ -f "$1/pid" ] && [ "$(cut -d" " -f1 "$1/pid" 2>/dev/null)" != "$$" ]; then
        return 0
    fi
    rm -rf "$1" 2>/dev/null
}

# 文件是否早于 N 秒（不依赖 find -mmin，toybox 兼容性更稳）
file_older_than() {
    _now=$(date +%s 2>/dev/null)
    _mt=$(stat -c %Y "$1" 2>/dev/null)
    # stat 失败（文件不存在/不支持）不能当成"很旧"，否则会把缺失的锁当过期
    [ -n "$_now" ] && [ -n "$_mt" ] || return 1
    case "$_now$_mt" in *[!0-9]*) return 1 ;; esac
    [ $((_now - _mt)) -gt "$2" ]
}

# ---- 真实内核版本 ----
# 选 KMI 必须用真实内核：/proc/sys/kernel/osrelease 可能被本模块的 uname 伪装改写，
# 用被改写的值去匹配会在伪装开启时选错 .ko（例如 6.12 内核匹配成 android15-6.6）。
real_kernel_release() {
    _rk=""
    # 判断 /proc/version 是否已被 proc_view 改写：拿它的 release 与内核参数里的目标值比对。
    # 不能只看 cfg_get proc_view（配置开着不等于当前 LKM 真改写过，可能刚 insmod、参数已复位），
    # 也不能只看存档（存档只在首次写入，内核升级后会过期）。
    _pv_fake=$(cat "${PV_PARAM_DIR:-/sys/module/susfs_guard_lkm/parameters}/proc_view_release" 2>/dev/null)
    _pv_is_fake=0
    if [ -n "$_pv_fake" ]; then
        _pv_now=$(sed -n 's/^Linux version \([^ ]*\) .*/\1/p' "${PROC_VERSION_FILE:-/proc/version}" 2>/dev/null | head -1)
        [ "$_pv_now" = "$_pv_fake" ] && _pv_is_fake=1
    fi
    if [ "$_pv_is_fake" = "1" ]; then
        _rk=$(grep '^release=' "$STATE/real_uname.txt" 2>/dev/null | head -1 | cut -d= -f2-)
        [ -n "$_rk" ] && { printf '%s\n' "$_rk"; return 0; }
        # 存档缺失时宁可返回空（让调用方明确失败），也不要拿伪装值去匹配 KMI
        return 0
    fi
    # 1) /proc/version 来自内核 banner，通常不受 utsname 伪装影响
    #    路径可覆盖，便于离线测试
    _pv=${PROC_VERSION_FILE:-/proc/version}
    if [ -r "$_pv" ]; then
        _pv_line=""
        read -r _pv_line  2>/dev/null < "$_pv"
        # 取第 3 个字段（uname -v 之后的 release），原来的 awk 换掉，省一次进程启动
        set -- $_pv_line
        _rk=${3:-}
        case "$_rk" in
            *android[0-9]*) case "$_rk" in [0-9]*.[0-9]*) ;; *) _rk="" ;; esac ;;
            *) _rk="" ;;
        esac
    fi
    # 2) 启动时落盘的真实内核快照
    if [ -z "$_rk" ] && [ -f "$STATE/real_uname.txt" ]; then
        _rk=$(grep '^release=' "$STATE/real_uname.txt" 2>/dev/null | head -1 | cut -d= -f2-)
    fi
    # 3) 最后才退回可能被伪装的 osrelease
    if [ -z "$_rk" ]; then
        _rk=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
    fi
    printf '%s' "$_rk"
}

# ---- sus_path 规则的作用域管理 ----
# 目标：清理时只删除本模块写入的路径，不动其他隐藏模块的规则。
# 节点路径可覆盖，便于离线测试。
SUSFS_PATH_NODE=${SUSFS_PATH_NODE:-/proc/susfs_path}

# 规则路径规范化：内核 sus_path 表会去掉末尾斜杠；用户配置里常见的 "dir/" 必须按 "dir" 比对
susfs_norm_path() {
    _snp_p=$1
    while [ "$_snp_p" != "/" ] && [ "${_snp_p%/}" != "$_snp_p" ]; do
        _snp_p=${_snp_p%/}
    done
    printf '%s' "$_snp_p"
}

# 符号链接路径（如 /data/adb/ksud -> /data/adb/ksu/bin/ksud、/data/data -> /data/user/0）
# 解析成内核规则里可能出现的规范路径；解析失败或未变化时返回 1
susfs_path_real() {
    _spr_in=$1
    command -v readlink >/dev/null 2>&1 || return 1
    _spr_out=$(readlink -f "$_spr_in" 2>/dev/null) || return 1
    [ -n "$_spr_out" ] || return 1
    _spr_out=$(susfs_norm_path "$_spr_out")
    [ "$_spr_out" != "$_spr_in" ] || return 1
    printf '%s' "$_spr_out"
}

# 在 /proc/susfs_path 中找规则行：原路径、去尾斜杠、符号链接目标路径任一命中都算已注册
susfs_path_node_line() {
    _snl_norm=$1
    _snl_node=${SUSFS_PATH_NODE:-/proc/susfs_path}
    [ -e "$_snl_node" ] || return 1
    while [ "$_snl_norm" != "/" ] && [ "${_snl_norm%/}" != "$_snl_norm" ]; do
        _snl_norm=${_snl_norm%/}
    done
    _snl_line=$(grep -m1 -F "path=$_snl_norm " "$_snl_node" 2>/dev/null)
    [ -n "$_snl_line" ] && { printf '%s\n' "$_snl_line"; return 0; }
    _snl_real=$(readlink -f "$_snl_norm" 2>/dev/null) || _snl_real=""
    if [ -n "$_snl_real" ]; then
        while [ "$_snl_real" != "/" ] && [ "${_snl_real%/}" != "$_snl_real" ]; do
            _snl_real=${_snl_real%/}
        done
        if [ "$_snl_real" != "$_snl_norm" ]; then
            _snl_line=$(grep -m1 -F "path=$_snl_real " "$_snl_node" 2>/dev/null)
            [ -n "$_snl_line" ] && { printf '%s\n' "$_snl_line"; return 0; }
        fi
    fi
    # Android 外置存储同一目录的常见别名（FUSE inode 相同，内核可能只保留一条规则）
    _snl_alt=""
    case "$_snl_norm" in
        /storage/emulated/0/*) _snl_alt=/sdcard/${_snl_norm#/storage/emulated/0/} ;;
        /sdcard/*) _snl_alt=/storage/emulated/0/${_snl_norm#/sdcard/} ;;
        /data_mirror/data_de/null/0/*) _snl_alt=/data/user_de/0/${_snl_norm#/data_mirror/data_de/null/0/} ;;
        /data/user_de/0/*) _snl_alt=/data_mirror/data_de/null/0/${_snl_norm#/data/user_de/0/} ;;
        /data_mirror/data_ce/null/0/*) _snl_alt=/data/user/0/${_snl_norm#/data_mirror/data_ce/null/0/} ;;
        /data/user/0/*) _snl_alt=/data_mirror/data_ce/null/0/${_snl_norm#/data/user/0/} ;;
        /storage/self/primary/*)
            _snl_rest=${_snl_norm#/storage/self/primary/}
            for _snl_cand in "/storage/emulated/0/$_snl_rest" "/sdcard/$_snl_rest"; do
                _snl_line=$(grep -m1 -F "path=$_snl_cand " "$_snl_node" 2>/dev/null)
                [ -n "$_snl_line" ] && { printf '%s\n' "$_snl_line"; return 0; }
            done
            ;;
    esac
    if [ -n "$_snl_alt" ]; then
        _snl_line=$(grep -m1 -F "path=$_snl_alt " "$_snl_node" 2>/dev/null)
        [ -n "$_snl_line" ] && { printf '%s\n' "$_snl_line"; return 0; }
    fi
    return 1
}

susfs_path_node_has() {
    _snh_p=$1
    _snh_node=${SUSFS_PATH_NODE:-/proc/susfs_path}
    [ -e "$_snh_node" ] || return 1
    while [ "$_snh_p" != "/" ] && [ "${_snh_p%/}" != "$_snh_p" ]; do
        _snh_p=${_snh_p%/}
    done
    grep -Fq "path=$_snh_p " "$_snh_node" 2>/dev/null && return 0
    susfs_path_node_line "$_snh_p" >/dev/null 2>&1
}

our_paths_file() { printf '%s' "$STATE/our_paths.txt"; }

# 删除单条规则；返回非 0 表示节点不支持或该条不存在
susfs_path_del() {
    _sp_p=$1
    while [ "$_sp_p" != "/" ] && [ "${_sp_p%/}" != "$_sp_p" ]; do
        _sp_p=${_sp_p%/}
    done
    [ -n "$_sp_p" ] || return 1
    [ -e "$SUSFS_PATH_NODE" ] || return 1
    echo "del $_sp_p" >> "$SUSFS_PATH_NODE" 2>/dev/null
    grep -F -q "path=$_sp_p " "$SUSFS_PATH_NODE" 2>/dev/null || return 0
    # 旧 LKM 的 /proc/susfs_path 可能没有节点 del 命令：再试 ksu_susfs CLI
    if [ -n "${BIN:-}" ] && [ -x "${BIN:-}" ] && "$BIN" del_sus_path "$_sp_p" >/dev/null 2>&1; then
        grep -F -q "path=$_sp_p " "$SUSFS_PATH_NODE" 2>/dev/null || return 0
    fi
    return 1
}

# 记录本模块成功写入的路径（去重）
record_our_path() {
    _rp_p=$1
    [ -n "$_rp_p" ] || return 0
    _rp_f="$STATE/our_paths.txt"
    [ -d "$STATE" ] || mkdir -p "$STATE" 2>/dev/null
    grep -Fqx -- "$_rp_p" "$_rp_f" 2>/dev/null || printf '%s\n' "$_rp_p" >> "$_rp_f"
}

unrecord_our_path() {
    _ur_p=$1
    [ -n "$_ur_p" ] || return 0
    _ur_f=$(our_paths_file)
    [ -f "$_ur_f" ] || return 0
    _ur_tmp="$_ur_f.tmp.$$"
    grep -Fvx -- "$_ur_p" "$_ur_f" > "$_ur_tmp" 2>/dev/null && mv -f "$_ur_tmp" "$_ur_f" 2>/dev/null
    rm -f "$_ur_tmp" 2>/dev/null
}

# replace_rules=1：只移除上一次记录的路径
clear_own_paths() {
    _op_f=$(our_paths_file)
    if [ ! -s "$_op_f" ]; then
        echo "[i] 无历史规则清单，跳过清理（不触碰其他模块的规则）"
        return 0
    fi
    _op_n=0; _op_fail=0
    _op_pending="$STATE/our_paths.pending.txt"
    : > "$_op_pending" 2>/dev/null
    while IFS= read -r _op_p || [ -n "$_op_p" ]; do
        [ -n "$_op_p" ] || continue
        if susfs_path_del "$_op_p"; then
            _op_n=$((_op_n + 1))
        else
            _op_fail=$((_op_fail + 1))
            printf '%s\n' "$_op_p" >> "$_op_pending" 2>/dev/null
        fi
    done < "$_op_f"
    # 删除失败的条目留在清单里，下次继续尝试，避免变成无法清理的孤儿规则
    if [ -s "$_op_pending" ]; then
        mv -f "$_op_pending" "$_op_f" 2>/dev/null
    else
        : > "$_op_f"
        rm -f "$_op_pending" 2>/dev/null
    fi
    echo "[i] 已移除本模块上次写入的规则: 成功 $_op_n 条，失败 $_op_fail 条"
    if [ "$_op_n" = "0" ] && [ "$_op_fail" -gt 0 ]; then
        echo "[!] 当前内核不支持 del，旧规则无法逐条移除；如需整表清空请显式设置 replace_rules=2"
    fi
}

# 去掉注释：只认行首或空白后的 #，路径里的 # 原样保留
# 配置文件读取（原在 pid_guard.sh —— doctor/service.sh 共用，故上移）
conf_get() {
    _cg_key=$1
    _cg_file=${2:-${CONF:-}}
    [ -n "$_cg_key" ] || return 1
    [ -n "$_cg_file" ] && [ -r "$_cg_file" ] || return 1
    grep -m1 "^$_cg_key=" "$_cg_file" 2>/dev/null | cut -d= -f2- | tr -d '\r'
}

# 规则文件行清洗（apply.sh 与 ctl.sh doctor 共用；原定义在 apply.sh）
clean_entry() {
    strip_comment "$1"
}

strip_comment() {
    # 纯内建零 fork 清洗：绝大多数行不含行内注释，省去每行 4 次 tr/sed 子进程开销
    _sk_v=${1%"$_CFG_CR"}
    _sk_v=${_sk_v#"${_sk_v%%[![:space:]]*}"}
    case "$_sk_v" in
        ''|'#'*) printf ''; return 0 ;;
        *[[:space:]]'#'*) _sk_v=$(printf '%s' "$_sk_v" | sed 's/[[:space:]][[:space:]]*#.*$//') ;;
    esac
    _sk_v=${_sk_v%"${_sk_v##*[![:space:]]}"}
    printf '%s' "$_sk_v"
}

# 首次迁移：旧版本用整表 clear 写入规则，没有留下清单。
# 以当前配置里声明的路径为候选逐条删除，只动配置内的路径。
clear_migrated_paths() {
    _cmp_cfg=$1
    [ -f "$_cmp_cfg" ] || return 0
    _cmp_n=0; _cmp_fail=0
    while IFS= read -r _cmp_line || [ -n "$_cmp_line" ]; do
        _cmp_p=$(strip_comment "$_cmp_line")
        [ -n "$_cmp_p" ] || continue
        case "$_cmp_p" in /*) ;; *) continue ;; esac
        if susfs_path_del "$_cmp_p"; then _cmp_n=$((_cmp_n + 1)); else _cmp_fail=$((_cmp_fail + 1)); fi
    done < "$_cmp_cfg"
    echo "[i] 首次迁移：按配置清理旧规则 成功 $_cmp_n 条，失败 $_cmp_fail 条"
    [ "$_cmp_n" = "0" ] && [ "$_cmp_fail" -gt 0 ] && echo "[!] 内核不支持 del，旧规则无法逐条移除"
    return 0
}

# 显式整表清空（replace_rules=2，会影响其他模块）
clear_all_paths() {
    [ -e "$SUSFS_PATH_NODE" ] || return 1
    echo clear >> "$SUSFS_PATH_NODE" 2>/dev/null || return 1
    : > "$(our_paths_file)"
}

# 当前 osrelease 与真实内核不一致 = uname 伪装正在生效
kernel_release_spoofed() {
    _os=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
    _real=$(real_kernel_release)
    [ -n "$_os" ] && [ -n "$_real" ] && [ "$_os" != "$_real" ]
}
# ---- 配置自愈 ----
# 覆盖面被模块升级/合并冲掉的情况：apply 成功后备份 config，启动时若发现缺失则还原。
backup_config() {
    [ -d "$CONFIG" ] || return 0
    mkdir -p "$STATE/config_backup" 2>/dev/null || return 0
    set --
    for _f in config.ini pid_guard.conf prop_spoof.conf sus_path.txt sus_path_loop.txt sus_mount.txt try_umount.txt hide_modules.txt skip_hide.txt sus_map.txt; do
        [ -f "$CONFIG/$_f" ] && set -- "$@" "$CONFIG/$_f"
    done
    [ "$#" -gt 0 ] && cp -f "$@" "$STATE/config_backup/" 2>/dev/null
    # 带时间戳的历史副本，保留最近 3 份（防止当前配置被默认值覆盖后备份也跟着丢）
    _stamp=$(date '+%Y%m%d-%H%M%S' 2>/dev/null)
    if [ -n "$_stamp" ] && [ -d "$STATE/config_backup" ]; then
        mkdir -p "$STATE/config_backup/history/$_stamp" 2>/dev/null
        # 历史快照必须覆盖全部配置文件：曾经只拷 config.ini + sus_path.txt，
        # 结果一次误写把另外 6 个规则文件清空后，历史里根本没有它们可恢复。
        set --
        for _f in config.ini pid_guard.conf prop_spoof.conf sus_path.txt sus_path_loop.txt \
                  sus_mount.txt try_umount.txt hide_modules.txt skip_hide.txt sus_map.txt; do
            [ -f "$STATE/config_backup/$_f" ] && set -- "$@" "$STATE/config_backup/$_f"
        done
        [ "$#" -gt 0 ] && cp -f "$@" "$STATE/config_backup/history/$_stamp/" 2>/dev/null
        ls -1dt "$STATE/config_backup/history"/* 2>/dev/null | tail -n +4 | while read -r _old; do
            rm -rf "$_old" 2>/dev/null
        done
    fi
}

restore_config_if_missing() {
    [ -f "$CONFIG/config.ini" ] && return 0
    [ -f "$STATE/config_backup/config.ini" ] || return 0
    mkdir -p "$CONFIG" 2>/dev/null || return 0
    # 只补缺失的文件：已有的规则文件可能是更新的，不能被旧备份覆盖
    _restored=0
    for _f in config.ini config.ini.default pid_guard.conf prop_spoof.conf sus_path.txt sus_path_loop.txt sus_mount.txt try_umount.txt hide_modules.txt skip_hide.txt sus_map.txt; do
        [ -f "$CONFIG/$_f" ] && continue
        [ -f "$STATE/config_backup/$_f" ] || continue
        cp -f "$STATE/config_backup/$_f" "$CONFIG/$_f" 2>/dev/null && _restored=$((_restored + 1))
    done
    [ "$_restored" -gt 0 ] && echo "[i] 检测到配置缺失，已从备份还原 $_restored 个文件"
}
# ---- 运行时能力探测 ----
# 特性位可能谎报（上游 #122 修复前），所以直接拿命令试一次。
# 结果缓存到 state/caps：<name>=1|0
CAPS_FILE_NAME="caps"

# 判定内核是否声明了某个 SUSFS 特性（不调用会改状态的命令）
susfs_feature_enabled() {
    _sfe_feat=$1
    [ -n "$_sfe_feat" ] || return 1
    _sfe_b=$(select_susfs_bin 2>/dev/null) || return 1
    "$_sfe_b" show enabled_features 2>/dev/null | grep -qx "$_sfe_feat"
}

# 记录一次实测失败：把该能力标记为不可用，避免重复尝试
caps_downgrade() {
    _cd_name=$1
    _cd_f="$STATE/$CAPS_FILE_NAME"
    [ -f "$_cd_f" ] || caps_refresh
    [ -f "$_cd_f" ] || return 0
    # 用 awk 重写，避免依赖 sed -i（部分机型/toybox 行为不一致）
    awk -v n="$_cd_name" '
        BEGIN { done = 0; src = 0 }
        $0 ~ "^" n "=" { print n "=0"; done = 1; next }
        $0 ~ "^" n "_src=" { print n "_src=probe"; src = 1; next }
        { print }
        END { if (!done) print n "=0"; if (!src) print n "_src=probe" }
    ' "$_cd_f" > "$_cd_f.tmp" 2>/dev/null && mv -f "$_cd_f.tmp" "$_cd_f" 2>/dev/null
}

caps_refresh() {
    mkdir -p "$STATE" 2>/dev/null
    _cr_f="$STATE/$CAPS_FILE_NAME"
    # 只读判定：特性位可能谎报（上游 #122），实测失败时由 caps_downgrade 降级为 0
    {
        if susfs_feature_enabled CONFIG_KSU_SUSFS_SUS_MOUNT; then echo "sus_mount=1"; else echo "sus_mount=0"; fi
        echo "sus_mount_src=feature"
        if susfs_feature_enabled CONFIG_KSU_SUSFS_TRY_UMOUNT; then echo "try_umount=1"; else echo "try_umount=0"; fi
        echo "try_umount_src=feature"
        echo "lkm=$([ -d /sys/module/susfs_guard_lkm ] && echo 1 || echo 0)"
        echo "boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
        echo "checked_at=$(date '+%F %T' 2>/dev/null)"
    } > "$_cr_f" 2>/dev/null
}

# /proc/susfs_hide_modules 的格式是：
#   hide_modules: 3/16 name(s), ...
#   names: susfs_guard_lkm kernelsu generic_pid_guard
# 模块名在 names: 行里以空格分隔 —— 必须按「词」匹配，不能按整行比较
# （曾经的回归：改成整行比较后 kernelsu 永远判为未隐藏）
hide_list_has() {
    _hl_f=${HIDE_MODULES_NODE:-/proc/susfs_hide_modules}
    [ -r "$_hl_f" ] || return 1
    while IFS= read -r _hl_l; do
        case " $_hl_l " in
            *" $1 "*) return 0 ;;
        esac
    done < "$_hl_f"
    return 1
}

cap_ok() {
    _cap_f="$STATE/$CAPS_FILE_NAME"
    _cap_bid=""
    read -r _cap_bid  2>/dev/null < /proc/sys/kernel/random/boot_id
    # LKM 装载状态也要参与判定：未加载时判定出的 0 不能留到加载之后
    _cap_lk=0
    [ -d /sys/module/susfs_guard_lkm ] && _cap_lk=1
    _cap_cached_bid=""
    _cap_cached_lk=""
    _cap_val=""
    if [ -f "$_cap_f" ]; then
        while IFS='=' read -r _k _v; do
            case "$_k" in
                boot_id) _cap_cached_bid=$_v ;;
                lkm) _cap_cached_lk=$_v ;;
                "$1") _cap_val=$_v ;;
            esac
        done < "$_cap_f"
    fi
    if [ ! -f "$_cap_f" ] || { [ -n "$_cap_bid" ] && [ "$_cap_bid" != "$_cap_cached_bid" ]; } || [ "$_cap_lk" != "$_cap_cached_lk" ]; then
        caps_refresh
        _cap_val=""
        while IFS='=' read -r _k _v; do
            [ "$_k" = "$1" ] && _cap_val=$_v
        done < "$_cap_f"
    fi
    [ "$_cap_val" = "1" ]
}

# ---- 诊断：ksu_susfs 通信失败排查 ----
# 输出两个二进制对同一内核的响应，便于判断是二进制 ABI 不匹配还是 LKM 问题。
diag_tooling() {
    _dt_rel=$(real_kernel_release 2>/dev/null)
    [ -n "$_dt_rel" ] || _dt_rel=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
    echo "osrelease=$_dt_rel"
    . "$MODDIR/kmi.sh" 2>/dev/null
    echo "kmi=$(select_kmi "$_dt_rel" "$MODDIR" 2>/dev/null)"
    echo "susfs_kernel=$(susfs_kernel_kind)"
    if lkm_present; then echo "lkm_marker=1"; else echo "lkm_marker=0"; fi
    echo "proc_nodes=$(ls /proc/susfs_* 2>/dev/null | tr '\n' ' ')"
    if [ -d /sys/module/susfs_guard_lkm ]; then echo "module_sysfs=susfs_guard_lkm"; else echo "module_sysfs=none"; fi
    echo "module_in_proc_modules=$(grep -ic susfs /proc/modules 2>/dev/null)"

    for _b in /data/adb/ksu/bin/ksu_susfs /data/adb/ap/bin/ksu_susfs "$MODDIR/bin/ksu_susfs_good"; do
        [ -x "$_b" ] || continue
        echo "--- $_b ---"
        _o=$("$_b" show version 2>&1); echo "show_version_rc=$? out=$_o"
        _o=$("$_b" show variant 2>&1); echo "show_variant_rc=$? out=$_o"
        _o=$("$_b" show enabled_features 2>&1 | head -3 | tr '\n' ' '); echo "features_head=$_o"
    done

    echo "--- dmesg ---"
    dmesg 2>/dev/null | grep -iE "susfs|supercall" | tail -8
}
# 读取 ELF 架构（判断 ksu_susfs 是否与本机匹配）
# 返回 aarch64 / x86_64 / arm / x86 / not-elf / missing / machine=N
elf_machine() {
    _elf_f=$1
    [ -f "$_elf_f" ] || { echo "missing"; return 0; }
    _elf_magic=$(od -An -tx1 -N4 "$_elf_f" 2>/dev/null | tr -d " \n")
    [ "$_elf_magic" = "7f454c46" ] || { echo "not-elf"; return 0; }
    _elf_lo=$(od -An -tu1 -j18 -N1 "$_elf_f" 2>/dev/null | tr -d " ")
    _elf_hi=$(od -An -tu1 -j19 -N1 "$_elf_f" 2>/dev/null | tr -d " ")
    _elf_m=$(( ${_elf_hi:-0} * 256 + ${_elf_lo:-0} ))
    case "$_elf_m" in
        183) echo "aarch64" ;;
        62)  echo "x86_64" ;;
        40)  echo "arm" ;;
        3)   echo "x86" ;;
        *)   echo "machine=$_elf_m" ;;
    esac
}
# 判断是否为「检测类应用自身的数据目录」：隐藏它们会让检测工具行为异常，
# 反而更容易被判为异常环境，因此默认跳过。
# 若 skip_hide.txt 缺失（例如升级时配置目录被跳过），按默认列表生成一份
ensure_skip_hide_file() {
    _esh_f="$CONFIG/skip_hide.txt"
    [ -f "$_esh_f" ] && return 0
    mkdir -p "$CONFIG" 2>/dev/null
    {
        echo "# 不隐藏的包名/路径片段，每行一个（子串匹配，支持 # 注释）"
        echo "# 隐藏检测类应用自己的数据目录会让它判定异常，需要时把包名加到这里"
        echo "duckdetector"
        echo "appvisibility"
        echo "nativecheck"
    } > "$_esh_f" 2>/dev/null && echo "[i] 已生成默认 config/skip_hide.txt"
}

# 需要跳过隐藏的包名从 config/skip_hide.txt 读取（每行一个子串，支持 # 注释）
# 零 fork 内建解析：每条 sus_path 都会调用一次，原来每行 4 次 sed/tr 导致 23 条规则多出 ~460 次 fork
is_detection_app_path() {
    _dia_p=$1
    [ -n "$_dia_p" ] || return 1
    _dia_f="$CONFIG/skip_hide.txt"
    [ -f "$_dia_f" ] || return 1
    case "$_dia_p" in
        *[A-Z]*) _dia_p=$(printf '%s' "$_dia_p" | tr 'A-Z' 'a-z') ;;
    esac
    while IFS= read -r _dia_pat || [ -n "$_dia_pat" ]; do
        _dia_pat=${_dia_pat%"$_CFG_CR"}
        _dia_pat=${_dia_pat#"${_dia_pat%%[![:space:]]*}"}
        case "$_dia_pat" in
            ''|'#'*) continue ;;
            *[[:space:]]'#'*) _dia_pat=$(printf '%s' "$_dia_pat" | sed 's/[[:space:]][[:space:]]*#.*$//') ;;
        esac
        _dia_pat=${_dia_pat%"${_dia_pat##*[![:space:]]}"}
        [ -n "$_dia_pat" ] || continue
        case "$_dia_pat" in
            *[A-Z]*) _dia_pat=$(printf '%s' "$_dia_pat" | tr 'A-Z' 'a-z') ;;
        esac
        case "$_dia_p" in *"$_dia_pat"*) return 0 ;; esac
    done < "$_dia_f"
    return 1
}
# ---- 兼容性检查 ----
# 检测环境里是否还有其他隐藏类模块，以及我们哪些开关可能与之互相影响。
_compat_active_mod() {
    _cm_dir=${COMPAT_MODULES_DIR:-/data/adb/modules}
    [ -d "$_cm_dir/$1" ] && [ ! -e "$_cm_dir/$1/disable" ] && [ ! -e "$_cm_dir/$1/remove" ]
}
_compat_neozygisk_active() {
    _cn_dir=${COMPAT_MODULES_DIR:-/data/adb/modules}
    _cn_data=${COMPAT_NEOZYGISK_DIR:-/data/adb/neozygisk}
    for _cn_m in "$_cn_dir"/*/; do
        [ -d "$_cn_m" ] || continue
        _cn_id=$(basename "$_cn_m")
        case "$_cn_id" in
            *neozygisk*|*NeoZygisk*)
                [ -e "$_cn_m/disable" ] || [ -e "$_cn_m/remove" ] || return 0
                ;;
        esac
    done
    if [ -d "$_cn_data" ] && ! _compat_active_mod zygisksu; then
        return 0
    fi
    return 1
}
_compat_lsposed_active() {
    _cl_dir=${COMPAT_MODULES_DIR:-/data/adb/modules}
    for _cl_m in "$_cl_dir"/*/; do
        [ -d "$_cl_m" ] || continue
        _cl_id=$(basename "$_cl_m")
        case "$_cl_id" in
            *lsposed*|*LSPosed*)
                [ -e "$_cl_m/disable" ] || [ -e "$_cl_m/remove" ] || return 0
                ;;
        esac
    done
    return 1
}
_compat_held_fd_bypass_on() {
    _ch_p=${COMPAT_HELD_FD_PARAM:-/sys/module/susfs_guard_lkm/parameters/held_fd_bypass}
    [ -r "$_ch_p" ] && [ "$(cat "$_ch_p" 2>/dev/null)" = "1" ]
}
compat_check() {
    _cc_mods=${COMPAT_MODULES_DIR:-/data/adb/modules}
    _cc_neo=${COMPAT_NEOZYGISK_DIR:-/data/adb/neozygisk}
    echo "--- 环境 ---"
    echo "osrelease=$(cat /proc/sys/kernel/osrelease 2>/dev/null)"
    echo "modules_present=$(ls "$_cc_mods" 2>/dev/null | tr '\n' ' ')"

    echo
    echo "--- 其他隐藏类模块 ---"
    _found=0
    for _m in "$_cc_mods"/*/; do
        [ -d "$_m" ] || continue
        _id=$(basename "$_m")
        [ "$_id" = "susfs_allinone" ] && continue
        case "$_id" in
            *[_Hh][Aa][Mm][Aa]*|*hma*|*YH*|*yhyc*|*hide*|*Hide*|*shamiko*|*Shamiko*|*lsposed*|*LSPosed*|*neozygisk*|*NeoZygisk*)
                _found=$((_found + 1))
                echo "  发现: $_id"
                ;;
        esac
    done
    [ "$_found" = "0" ] && echo "  未发现其他隐藏类模块"

    echo
    echo "--- 我们的相关开关 ---"
    cfg_load
    echo "replace_rules=${replace_rules:-0}      # 1 = 只清理本模块写入的路径；2 = 整表清空（会影响别的模块）"
    echo "auto_try_umount=${auto_try_umount:-0}       # 自动把模块挂载加入卸载列表"

    echo
    echo "--- 建议 ---"
    _cc_hide_adb=0
    grep -Eq '^[[:space:]]*/data/adb/*[[:space:]]*(#.*)?$' "$CONFIG/sus_path.txt" 2>/dev/null && _cc_hide_adb=1
    if [ "$_cc_hide_adb" = "1" ]; then
        if _compat_neozygisk_active; then
            echo "  · 检测到 NeoZygisk 且 sus_path 隐藏了 /data/adb：zygote 重启时可能因 dlopen libzygisk.so ENOENT 循环崩溃，建议移除 /data/adb 或改用 Zygisk Next"
        elif [ -d "$_cc_neo" ] && _compat_active_mod zygisksu; then
            echo "  · 备注：检测到残留目录 $_cc_neo，但当前启用的是 Zygisk Next（zygisksu），可按需清理该残留目录"
        fi
        if _compat_lsposed_active; then
            if _compat_held_fd_bypass_on; then
                echo "  · LSPosed + /data/adb：当前 fork LKM 已启用 held_fd_bypass，可兼容 LSPosed 管理器通过 /proc/self/fd 加载 manager.apk"
            else
                echo "  · 检测到 LSPosed 且 sus_path 隐藏了 /data/adb：LSPosed v2.x 管理器通过 /proc/self/fd 读取 manager.apk 可能闪退（get manager pkginfo: pkg=null）。建议开启 fork LKM（use_fork_lkm=1），或在 KernelSU 超级用户中为 LSPosed（org.lsposed.manager）关闭「卸载模块」，或移除 /data/adb"
            fi
        fi
    fi
    if [ "${spoof_uname:-0}" = "1" ]; then
        _cc_pvd=${PV_PARAM_DIR:-/sys/module/susfs_guard_lkm/parameters}
        if [ ! -e "$_cc_pvd/proc_view" ]; then
            echo "  · 检测到 spoof_uname=1 但当前 LKM 无 proc_view 参数（官方或内置版）：uname 与 /proc/version 不一致会被检测为「检测到内核版本欺骗 / 伪装内核」，建议开启 use_fork_lkm=1 并重启"
        else
            _cc_pvs=$(cat "$_cc_pvd/proc_view_status" 2>/dev/null)
            case "$_cc_pvs" in
                *"enabled=1"*) ;;
                *) echo "  · 检测到 spoof_uname=1 但 proc_view 未生效（${_cc_pvs:-unknown}）：请开启 proc_view=1 并重新应用，以免 /proc/version 与 uname 不一致被报「伪装内核」" ;;
            esac
        fi
    fi
    [ "${replace_rules:-0}" = "2" ] && echo "  · replace_rules=2：会清空其他模块写入的 sus_path，除非确有需要建议改 0"
    [ "${auto_try_umount:-0}" = "1" ] && [ "$_found" -gt 0 ] && echo "  · 存在其他隐藏模块时，auto_try_umount 建议关掉再排查"
    echo "  · 出现异常时的最快排查：replace_rules=0、auto_try_umount=0"
}

# ---- 加载失败诊断：errno 解释 + 共存模块冲突 ----
# 只在加载失败时调用，可以慢一点；所有输入都留了环境变量缝，便于离线测试
_LD_MODULES_DIR=${LD_MODULES_DIR:-/data/adb/modules}
_LD_SELF=susfs_allinone

errno_meaning() {
    case "$1" in
        1)  echo "EPERM（内核拒绝加载：modules_disabled / 强制签名 / lockdown）" ;;
        12) echo "ENOMEM（内核内存不足）" ;;
        13) echo "EACCES（权限不足，常见于 SELinux 或只读 /proc）" ;;
        14) echo "EFAULT（模块镜像与内核结构不匹配：多半是 KMI/布局不对）" ;;
        16) echo "EBUSY（模块正被占用或正在加载）" ;;
        17) echo "EEXIST（同名模块已经在内核里）" ;;
        22) echo "EINVAL（镜像头或参数非法）" ;;
        38) echo "ENOSYS（内核没实现 finit_module）" ;;
        61) echo "ENODATA（内核侧模块验签失败/缺签名：多半开了 CONFIG_MODULE_SIG_FORCE）" ;;
        *)  echo "" ;;
    esac
}

# EACCES(13) 专项诊断：把三个真实开关读出来打印，而不是只给一段泛泛的建议。
# 路径都留了环境变量缝（INSMOD_*_FILE / INSMOD_MODULES_DIR），离线测试可替换。
# 判定口径：
#   modules_disabled=1        → 内核已关闭模块加载，LKM 路线不可行
#   lockdown=integrity|confidentiality → 内核完整性策略，pkcs7 缺签名即 EACCES
#   CONFIG_MODULE_SIG_FORCE=y → 必须用内核认可的证书签名
#   SELinux Enforcing + avc denied → 策略拒绝 finit_module，需管理器放行
insmod_eacces_diagnose() {
    _ed_md=${INSMOD_MODULES_DISABLED_FILE:-/proc/sys/kernel/modules_disabled}
    _ed_ld=${INSMOD_LOCKDOWN_FILE:-/sys/kernel/security/lockdown}
    _ed_cg=${INSMOD_CONFIG_GZ_FILE:-/proc/config.gz}
    _ed_md_v=$(cat "$_ed_md" 2>/dev/null)
    _ed_ld_v=$(cat "$_ed_ld" 2>/dev/null)
    [ -n "$_ed_md_v" ] && echo "[i] modules_disabled=$_ed_md_v"
    [ -n "$_ed_ld_v" ] && echo "[i] lockdown=$_ed_ld_v"
    if [ -r "$_ed_cg" ] && command -v zcat >/dev/null 2>&1; then
        _ed_sig=$(zcat "$_ed_cg" 2>/dev/null | grep -E "^(CONFIG_MODULE_SIG_FORCE|CONFIG_MODULE_SIG)=|^CONFIG_SECURITY_LOCKDOWN" | tr "\n" " ")
        [ -n "$_ed_sig" ] && echo "[i] 内核配置: $_ed_sig"
    fi
    _ed_se=$(getenforce 2>/dev/null)
    [ -n "$_ed_se" ] && echo "[i] SELinux=$_ed_se"
    # dmesg 里的拒绝原因：avc denied / module verification failed 两类最常见
    if command -v dmesg >/dev/null 2>&1; then
        _ed_dm=$(dmesg 2>/dev/null | tail -60 | grep -iE "avc: *denied|module verification failed|PKCS#7|Key was rejected|signature" | tail -3)
        [ -n "$_ed_dm" ] && { echo "[i] 内核日志证据:"; printf "%s\n" "$_ed_dm" | sed "s/^/    /"; }
    fi
    case "$_ed_md_v" in
        1) echo "[!] modules_disabled=1：内核已锁定模块加载，任何 LKM 都装不进去"
           echo "    需要改用内核内置 SUSFS 的系统镜像，或换内核" ;;
    esac
    case "$_ed_ld_v" in
        *integrity*|*confidentiality*)
           echo "[!] lockdown 已启用：模块必须用内核信任的证书签名，未签名模块必然 EACCES" ;;
    esac
    # 返回值只用于「是否已给出结论」，不改变主流程
    return 0
}

# 列出「其它会加载内核模块的模块」：装了的、未停用的、且带 .ko 的
list_lkm_modules() {
    [ -d "$_LD_MODULES_DIR" ] || return 0
    for _lm_d in "$_LD_MODULES_DIR"/*; do
        [ -d "$_lm_d" ] || continue
        _lm_n=$(basename "$_lm_d")
        [ "$_lm_n" = "$_LD_SELF" ] && continue
        [ -f "$_lm_d/disable" ] && continue
        _lm_k=$(find "$_lm_d" -name '*.ko' 2>/dev/null | head -n 3 | sed "s#^$_lm_d/##" | tr '\n' ' ')
        [ -n "$_lm_k" ] || continue
        printf '%s|%s\n' "$_lm_n" "$_lm_k"
    done
}

# 内核日志来源（可注入）
_klog_read() {
    if [ -n "${LD_KLOG_SRC:-}" ] && [ -r "${LD_KLOG_SRC}" ]; then
        cat "$LD_KLOG_SRC" 2>/dev/null
    else
        dmesg 2>/dev/null
    fi
}

diag_load_failure() {
    _dl_errno=${1:-}
    echo "[i] ---- 加载失败诊断 ----"
    _dl_mean=$(errno_meaning "$_dl_errno")
    case "$_dl_errno" in
        14|22)
            # EFAULT/EINVAL：ABI 相近但结构/符号对不上，值得试同版本的其它 KMI
            _dl_adj=$(adjacent_kmi_hint "$KMI" 2>/dev/null)
            [ -n "$_dl_adj" ] && echo "[i] $_dl_adj"
            ;;
        2|8|38|61)
            echo "[i] $(suggest_kmi_hint "$(uname -r)")"
            ;;
    esac
    [ -n "$_dl_mean" ] && echo "[i] errno $_dl_errno = $_dl_mean"

    # 1) 内核里已经有的相关模块（EEXIST/EBUSY 的头号原因）
    _dl_loaded=""
    # 优先看 /sys/module：hide_modules 只过滤 /proc/modules 与 kallsyms，/sys/module 仍可见。
    # 否则在开了隐藏的设备上，这条诊断永远"看不见冲突"（真机验证过：/proc/modules 0 条，/sys/module 有）
    _dl_sysmod=${LD_SYS_MODULE_DIR:-/sys/module}
    if [ -d "$_dl_sysmod" ]; then
        _dl_loaded=$(ls "$_dl_sysmod" 2>/dev/null \
            | grep -E '^(susfs|kernelsu|ksu|kpatch|apatch|generic_pid_guard)' \
            | head -n 6 | tr '\n' ' ')
    fi
    if [ -z "$_dl_loaded" ] && [ -r "${LD_PROC_MODULES:-/proc/modules}" ]; then
        _dl_loaded=$(grep -E '^(susfs|kernelsu|ksu|kpatch|apatch|generic_pid_guard|kernelsu_next)' \
            "${LD_PROC_MODULES:-/proc/modules}" 2>/dev/null | awk '{print $1"(used=" $3 ")"}' | head -n 6 | tr '\n' ' ')
    fi
    if [ -n "$_dl_loaded" ]; then
        echo "[i] 内核里已有相关模块（来自 /sys/module；/proc/modules 可能被隐藏）: $_dl_loaded"
        case "$_dl_errno" in
            17|16) echo "    [!] 这与 errno 17/16 一致：大概率是别的模块/上次的自己已经把同名模块加载了" ;;
        esac
    fi

    # 2) 其它会加载内核模块的模块
    _dl_others=$(list_lkm_modules)
    if [ -n "$_dl_others" ]; then
        echo "[!] 同时装了会加载内核模块的模块（可能互相冲突）:"
        printf '%s\n' "$_dl_others" | while IFS='|' read -r _dl_n _dl_k; do
            echo "    - $_dl_n : $_dl_k"
        done
        echo "    [i] 建议：在管理器里先停用上面这些模块，单独验证本模块能否加载；"
        echo "        如果能加载，说明是共存冲突（它们先占用了符号或先加载了同类模块）"
    fi

    # 3) 是否有别的进程正在 insmod（并发加载）
    _dl_busy=""
    for _dl_c in /proc/[0-9]*/comm; do
        _dl_v=$(cat "$_dl_c" 2>/dev/null)
        case "$_dl_v" in
            insmod|ksud|susfs_insmod) _dl_pid=${_dl_c#/proc/}; _dl_busy="$_dl_busy ${_dl_pid%/*}" ;;
        esac
    done
    if [ -n "$_dl_busy" ]; then
        echo "[!] 检测到其它进程正在加载模块（并发 insmod/ksud）:$_dl_busy"
        echo "    [i] 建议：等它结束再重试；开机阶段多个模块同时 insmod 容易撞 EBUSY/EEXIST"
    fi

    # 4) 内核日志里的关键行（真正的原因通常只在这里）
    _dl_log=$(_klog_read | tail -n 400 | grep -Ei \
        "unknown symbol|disagrees about version|module verification failed|key was rejected|exec format error|version magic|no symbol version|invalid module format|module layout" \
        | tail -n 6)
    if [ -n "$_dl_log" ]; then
        echo "[!] 内核日志关键行:"
        printf '%s\n' "$_dl_log" | sed 's/^/    /'
        case "$_dl_log" in
            *"disagrees about version"*|*"no symbol version"*)
                echo "    [i] 说明：符号版本对不上 —— KMI 选错了或内核开了 CONFIG_MODVERSIONS，换相邻 KMI 试" ;;
            *"unknown symbol"*)
                echo "    [i] 说明：内核缺少该符号（多半是 KMI 不匹配或厂商改过内核）" ;;
            *"module verification failed"*|*"Key was rejected"*)
                echo "    [i] 说明：模块签名校验失败（内核开了强制签名）" ;;
            *"exec format error"*|*"invalid module format"*)
                echo "    [i] 说明：镜像格式/架构不符（KMI 或 arm64 目标不对）" ;;
        esac
    fi

    # 4b) 内核加载限制实测（errno 61/1 最相关：验签失败 / 禁载）
    case "$_dl_errno" in
        1|61)
            _dl_msd=$(cat /proc/sys/kernel/modules_disabled 2>/dev/null)
            [ -n "$_dl_msd" ] && echo "[i] modules_disabled=$_dl_msd"
            if [ -r /sys/kernel/security/lockdown ]; then
                echo "[i] lockdown=$(cat /sys/kernel/security/lockdown 2>/dev/null)"
            fi
            _dl_gz=${LD_CONFIG_GZ:-/proc/config.gz}
            if [ -r "$_dl_gz" ] && command -v zcat >/dev/null 2>&1; then
                _dl_sig=$(zcat "$_dl_gz" 2>/dev/null | grep -E '^CONFIG_MODULE_SIG(_FORCE|_ALL)?=|^CONFIG_MODULES=' | tr '
' ' ')
                if [ -n "$_dl_sig" ]; then
                    echo "[i] 内核配置: $_dl_sig"
                    case "$_dl_sig" in
                        *CONFIG_MODULE_SIG_FORCE=y*)
                            echo "    [!] 该内核强制模块签名：未签名的第三方 LKM 无法加载"
                            echo "        只能改用「内核内置 SUSFS」的内核，或在自编内核里关掉 CONFIG_MODULE_SIG_FORCE"
                            ;;
                    esac
                fi
            else
                echo "[i] 读不到 /proc/config.gz，无法直接确认签名配置（可用自编内核的 .config 对照）"
            fi
            ;;
    esac

    # 5) 收集建议
    echo "[i] 建议一并提供的诊断信息:"
    echo "    uname -r、cat /proc/sys/kernel/modules_disabled 2>/dev/null"
    echo "    ls /data/adb/modules（看还有哪些模块在加载 .ko）"
    echo "    sh ctl.sh kmiinfo（含 suggest_kmi 建议值）"
    return 0
}

# ---- 第三级回退：不依赖 ksu_susfs，直接写 /proc/susfs_* 节点 ----
# 场景：管理器自带的 ksu_susfs 与本内核 ABI 不符、模块备份也跑不起来，
# 但内核侧节点仍可用。此时规则仍应能下发，只是部分能力（loop / uname 伪装 /
# try_umount）没有节点接口，会明确提示不支持。

susfs_node_ready() {
    _snr_node=${SUSFS_PATH_NODE:-/proc/susfs_path}
    [ -e "$_snr_node" ]
}

# 添加 sus_path：先走 ksu_susfs 命令，失败再直接写节点并回读校验
susfs_path_add() {
    _sap_in=$1
    [ -n "$_sap_in" ] || return 1
    _sap_p=$_sap_in
    while [ "$_sap_p" != "/" ] && [ "${_sap_p%/}" != "$_sap_p" ]; do
        _sap_p=${_sap_p%/}
    done
    _sap_node=${SUSFS_PATH_NODE:-/proc/susfs_path}
    if [ -n "${BIN:-}" ] && [ -x "${BIN:-}" ] && "$BIN" add_sus_path "$_sap_p" >/dev/null 2>&1; then
        if [ -e "$_sap_node" ]; then
            # 快速精确命中：绝大多数规则直接匹配 path=$_sap_p，省去符号链接/别名回退开销
            grep -Fq "path=$_sap_p " "$_sap_node" 2>/dev/null && return 0
            susfs_path_node_has "$_sap_p" && return 0
            [ "$_sap_in" != "$_sap_p" ] && susfs_path_node_has "$_sap_in" && return 0
        else
            return 0
        fi
    fi
    [ -e "$_sap_node" ] || return 1
    if ! printf 'add %s\n' "$_sap_p" >> "$_sap_node" 2>/dev/null; then
        # 内核拒绝重复 inode/别名时写节点会失败；已有同路径/符号链接/存储别名规则即视为生效
        susfs_path_node_has "$_sap_p" && return 0
        return 1
    fi
    # 真内核会渲染成 path=<p> ...；离线夹具里写入行原样保留，两种都算成功
    grep -Fq "path=$_sap_p " "$_sap_node" 2>/dev/null || susfs_path_node_has "$_sap_p" 2>/dev/null || grep -Fxq "add $_sap_p" "$_sap_node" 2>/dev/null
}

# AVC 伪装：节点通道（CLI 与 LKM 参数都不可用时的最后一条路）
susfs_avc_node_set() {
    _san_v=$1
    _san_node=${SUSFS_AVC_NODE:-/proc/susfs_avc_spoof}
    [ -e "$_san_node" ] || return 1
    printf '%s\n' "$_san_v" > "$_san_node" 2>/dev/null || return 1
    _san_now=$(cat "$_san_node" 2>/dev/null)
    _san_now=${_san_now%% *}
    [ "$_san_now" = "$_san_v" ]
}

# ---- 加载前符号预检（audit 建议：失败前就知道缺什么）----
# 符号清单由 tools/gen_lkm_symbols.py 从 .ko 的 ELF 未定义符号生成，
# 运行时在 /proc/kallsyms 里核对（kptr_restrict=2 会隐藏地址，但符号名仍可见）。
LKM_SYMBOLS_DIR=${LKM_SYMBOLS_DIR:-$MODDIR/lib/symbols}
KALLSYMS_FILE=${KALLSYMS_FILE:-/proc/kallsyms}

lkm_symbols_check() {
    # $1 = KMI（如 android15-6.6）；返回 0 表示全部可解析
    _lsc_kmi=$1
    _lsc_file="$LKM_SYMBOLS_DIR/$_lsc_kmi.symbols"
    [ -r "$_lsc_file" ] || return 0
    [ -r "$KALLSYMS_FILE" ] || return 0
    command -v awk >/dev/null 2>&1 || return 0
    _lsc_tmp=${TMPDIR:-$STATE}
    mkdir -p "$_lsc_tmp" 2>/dev/null
    _lsc_syms="$_lsc_tmp/.lkm_sym_want.$$"
    _lsc_missing="$_lsc_tmp/.lkm_sym_missing.$$"
    # tr -d CR：清单万一带 CRLF 也照样比对（生成脚本已改 LF，这里兜底）
    tr -d '\r' < "$_lsc_file" 2>/dev/null | grep -v '^$' > "$_lsc_syms"
    _lsc_total=$(grep -c . "$_lsc_syms" 2>/dev/null)
    _lsc_ks=$(grep -c . "$KALLSYMS_FILE" 2>/dev/null)
    if [ "${_lsc_total:-0}" -eq 0 ] || [ "${_lsc_ks:-0}" -eq 0 ]; then
        rm -f "$_lsc_syms" "$_lsc_missing" 2>/dev/null
        return 0   # 读不到清单或读不到 kallsyms：不阻断，交给实际加载
    fi
    # 只比 kallsyms 的第 3 字段（精确匹配），避免 kmalloc 被 kmalloc_caches 满足
    awk 'NR==FNR { want[$0] = 1; next } { delete want[$3] } END { for (k in want) print k }' \
        "$_lsc_syms" "$KALLSYMS_FILE" > "$_lsc_missing" 2>/dev/null
    _lsc_n=$(grep -c . "$_lsc_missing" 2>/dev/null)
    _lsc_ok=$(( ${_lsc_total:-0} - ${_lsc_n:-0} ))
    if [ "${_lsc_n:-0}" = "0" ]; then
        echo "[i] 符号预检：$_lsc_ok/$_lsc_total 全部可解析"
        rm -f "$_lsc_syms" "$_lsc_missing" 2>/dev/null
        return 0
    fi
    echo "[!] 符号预检：$_lsc_kmi 有 $_lsc_n 个符号本机内核没有（很可能加载失败）"
    echo "    缺失示例: $(head -n 5 "$_lsc_missing" | tr '\n' ' ')"
    echo "    建议: 换 KMI（ctl.sh suggest_kmi 会给建议）或等该内核适配"
    rm -f "$_lsc_syms" "$_lsc_missing" 2>/dev/null
    return 1
}


# ---- KMI 建议器：未匹配内核串 → 最接近的打包 KMI ----
# 依据：主版本（5.10/5.15/6.1/6.6/6.12/6.18）+ 内核串里的 androidNN 提示。
suggest_kmi() {
    _sk_rel=${1:-$(uname -r)}
    _sk_major=$(printf "%s" "$_sk_rel" | sed -n "s/^\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p")
    _sk_android=$(printf "%s" "$_sk_rel" | sed -n "s/.*android\([0-9][0-9]*\).*/\1/p")
    [ -n "$_sk_major" ] || { printf "%s" ""; return 1; }
    _sk_cands=""
    for _sk_f in "$MODDIR"/lib/susfs_guard_lkm-*.ko; do
        [ -e "$_sk_f" ] || continue
        _sk_kmi=${_sk_f##*/susfs_guard_lkm-}
        _sk_kmi=${_sk_kmi%.ko}
        _sk_ver=${_sk_kmi#*-}
        [ "$_sk_ver" = "$_sk_major" ] || continue
        _sk_cands="$_sk_cands $_sk_kmi"
    done
    for _sk_c in $_sk_cands; do
        case "$_sk_c" in
            *"android$_sk_android-"*) printf "%s" "$_sk_c"; return 0 ;;
        esac
    done
    # 没对上 androidNN：同版本只打包了一个就直接给，多个则给第一个并说明
    set -- $_sk_cands
    [ -n "${1:-}" ] || return 1
    printf "%s" "$1"
    return 0
}

suggest_kmi_hint() {
    # 供人读的一行建议；参数是内核串
    _skh_rel=${1:-$(uname -r)}
    _skh_kmi=$(suggest_kmi "$_skh_rel" 2>/dev/null)
    if [ -n "$_skh_kmi" ]; then
        printf "最接近的可选 KMI：%s（配置里设 force_kmi=%s 后重试）" "$_skh_kmi" "$_skh_kmi"
    else
        printf "本模块未打包与 %s 同版本的 LKM；可试相邻版本 KMI，或改用内置 SUSFS 的内核" "$_skh_rel"
    fi
}

# errno 14/22：ABI 相近但符号/结构不一致，值得试相邻 KMI
adjacent_kmi_hint() {
    _akh_kmi=${1:-}
    [ -n "$_akh_kmi" ] || return 0
    _akh_ver=${_akh_kmi#*-}
    _akh_out=""
    for _akh_f in "$MODDIR"/lib/susfs_guard_lkm-*.ko; do
        [ -e "$_akh_f" ] || continue
        _akh_c=${_akh_f##*/susfs_guard_lkm-}; _akh_c=${_akh_c%.ko}
        [ "$_akh_c" = "$_akh_kmi" ] && continue
        [ "${_akh_c#*-}" = "$_akh_ver" ] && _akh_out="$_akh_out $_akh_c"
    done
    [ -n "$_akh_out" ] || return 0
    printf "同版本其它 KMI 可试：%s" "$(printf "%s" "$_akh_out" | sed "s/^ //")"
}

# ---- 规则健康度自检（ctl.sh doctor 与离线测试共用）----
# 参数：配置目录（缺省 $CONFIG）。输出 WARN/MISS/NOTE 行与计数，返回 0 恒。
doctor_scan() {
    _ds_dir=${1:-$CONFIG}
    _ds_bad=0
    _ds_note() { printf '%-8s %s\n' "$1" "$2"; }
    echo "== 规则健康度自检 =="

    _ds_f="$_ds_dir/sus_path.txt"
    if [ -f "$_ds_f" ]; then
        _ds_seen=""
        while IFS= read -r _ds_l || [ -n "$_ds_l" ]; do
            _ds_p=$(susfs_norm_path "$(clean_entry "$_ds_l")")
            [ -n "$_ds_p" ] || continue
            case "$_ds_p" in
                /*) ;;
                *) _ds_note "WARN" "sus_path 非绝对路径: $_ds_p"; _ds_bad=$((_ds_bad + 1)); continue ;;
            esac
            case ",$_ds_seen," in
                *",$_ds_p,"*) _ds_note "WARN" "sus_path 重复条目: $_ds_p"; _ds_bad=$((_ds_bad + 1)); continue ;;
            esac
            _ds_seen="$_ds_seen,$_ds_p"
            if [ "$_ds_p" = "/data/adb" ]; then
                if _compat_neozygisk_active; then
                    _ds_note "WARN" "检测到 NeoZygisk 且隐藏了 /data/adb（zygote 重启时可能触发 libzygisk.so ENOENT 循环崩溃）"
                    _ds_bad=$((_ds_bad + 1))
                fi
                if _compat_lsposed_active && ! _compat_held_fd_bypass_on; then
                    _ds_note "WARN" "检测到 LSPosed 且隐藏了 /data/adb（未启用 fork LKM held_fd_bypass；管理器可能因 /proc/self/fd 读取 manager.apk 失败而闪退，可开 use_fork_lkm=1 或在 KernelSU 对 LSPosed 关闭卸载模块）"
                    _ds_bad=$((_ds_bad + 1))
                fi
            fi
            if [ ! -e "$_ds_p" ]; then
                _ds_note "MISS" "sus_path 路径不存在: $_ds_p（临时路径请用 sus_path_loop.txt）"
                _ds_bad=$((_ds_bad + 1))
            elif is_detection_app_path "$_ds_p" 2>/dev/null; then
                _ds_note "WARN" "sus_path 落在检测类应用目录（会被 apply 跳过）: $_ds_p"
                _ds_bad=$((_ds_bad + 1))
            fi
        done < "$_ds_f"
    fi

    _ds_fl="$_ds_dir/sus_path_loop.txt"
    if [ -f "$_ds_fl" ]; then
        while IFS= read -r _ds_l || [ -n "$_ds_l" ]; do
            _ds_p=$(clean_entry "$_ds_l")
            [ -n "$_ds_p" ] || continue
            [ -e "$_ds_p" ] && _ds_note "NOTE" "sus_path_loop 里的路径已存在，可移到 sus_path: $_ds_p"
        done < "$_ds_fl"
    fi

    _ds_fm="$_ds_dir/hide_modules.txt"
    if [ -f "$_ds_fm" ]; then
        while IFS= read -r _ds_m || [ -n "$_ds_m" ]; do
            _ds_m=$(clean_entry "$_ds_m")
            [ -n "$_ds_m" ] || continue
            if [ ! -e "/sys/module/$_ds_m" ] && ! hide_list_has "$_ds_m"; then
                _ds_note "NOTE" "hide_modules 里的模块当前不存在（重启后可能才有）: $_ds_m"
            fi
        done < "$_ds_fm"
    fi

    _ds_fp="$_ds_dir/pid_guard.conf"
    if [ -f "$_ds_fp" ]; then
        _ds_en=$(conf_get enabled "$_ds_fp" 2>/dev/null)
        _ds_u=$(conf_get target_uids "$_ds_fp" 2>/dev/null)
        _ds_c=$(conf_get target_comms "$_ds_fp" 2>/dev/null)
        if [ "$_ds_en" = "1" ] && [ -z "$_ds_u" ] && [ -z "$_ds_c" ]; then
            _ds_note "WARN" "pid_guard 已启用但 UID 与进程名都为空（不会命中任何进程）"
            _ds_bad=$((_ds_bad + 1))
        fi
        # * 只能出现在每一项末尾（前缀匹配）：逐项检查，而不是拿 "," 猜
        _ds_r=$_ds_c
        while [ -n "$_ds_r" ]; do
            case "$_ds_r" in
                *,*) _ds_t=${_ds_r%%,*}; _ds_r=${_ds_r#*,} ;;
                *) _ds_t=$_ds_r; _ds_r="" ;;
            esac
            [ -n "$_ds_t" ] || continue
            if [ "$_ds_t" = "*" ]; then
                _ds_note "WARN" "pid_guard 不接受裸 *（要么写具体进程名，要么写成前缀）"
                _ds_bad=$((_ds_bad + 1))
                continue
            fi
            # 合法形式只有「尾部一个 *」或「不含 *」；先用 % 去掉尾部星号，再看是否仍含 *
            # 且前缀长度须在 [4, 15]、含 >=3 个字母数字、非泛用前缀（与 pid_guard_ctl.sh / 内核一致）
            case "$_ds_t" in
                *'*')
                    _ds_head=${_ds_t%'*'}
                    case "$_ds_head" in
                        ''|*'*'*) _ds_note "WARN" "pid_guard 的 * 只能作后缀（前缀匹配）: $_ds_t"; _ds_bad=$((_ds_bad + 1)); continue ;;
                    esac
                    if [ "${#_ds_head}" -lt 4 ] || [ "${#_ds_head}" -ge 16 ]; then
                        _ds_note "WARN" "pid_guard 通配前缀长度须为 4-15: $_ds_t"; _ds_bad=$((_ds_bad + 1)); continue
                    fi
                    _ds_alnum=$(printf '%s' "$_ds_head" | tr -cd 'A-Za-z0-9')
                    if [ "${#_ds_alnum}" -lt 3 ]; then
                        _ds_note "WARN" "pid_guard 通配前缀至少含 3 个字母数字: $_ds_t"; _ds_bad=$((_ds_bad + 1)); continue
                    fi
                    _ds_base=$(printf '%s' "$_ds_head" | tr 'A-Z' 'a-z')
                    while :; do
                        case "$_ds_base" in
                            *[._/:-]) _ds_base=${_ds_base%?} ;;
                            *) break ;;
                        esac
                    done
                    case "$_ds_base" in
                        com|org|net|app|android|system|vendor|zygote|kworker|init|binder|media|thread|surface)
                            _ds_note "WARN" "pid_guard 通配前缀过宽: $_ds_t"; _ds_bad=$((_ds_bad + 1)) ;;
                    esac
                    ;;
                *)
                    ;;
            esac
        done
        _ds_ex=$(conf_get exclude_comms "$_ds_fp" 2>/dev/null)
        case "$_ds_ex" in
            *'*'*) _ds_note "WARN" "pid_guard exclude_comms 不允许通配符 *"; _ds_bad=$((_ds_bad + 1)) ;;
        esac
        _ds_ur=$_ds_u
        while [ -n "$_ds_ur" ]; do
            case "$_ds_ur" in
                *,*) _ds_ut=${_ds_ur%%,*}; _ds_ur=${_ds_ur#*,} ;;
                *) _ds_ut=$_ds_ur; _ds_ur="" ;;
            esac
            case "$_ds_ut" in
                *-*)
                    _ds_lo=${_ds_ut%%-*}; _ds_hi=${_ds_ut#*-}
                    case "$_ds_lo$_ds_hi" in
                        ''|*[!0-9]*) _ds_note "WARN" "pid_guard UID 范围非法: $_ds_ut"; _ds_bad=$((_ds_bad + 1)) ;;
                        *) [ "$_ds_lo" -le "$_ds_hi" ] 2>/dev/null || { _ds_note "WARN" "pid_guard UID 范围起止倒序: $_ds_ut"; _ds_bad=$((_ds_bad + 1)); } ;;
                    esac
                    ;;
            esac
        done
    fi

    _ds_fmo="$_ds_dir/sus_mount.txt"
    if [ -f "$_ds_fmo" ]; then
        while IFS= read -r _ds_mo || [ -n "$_ds_mo" ]; do
            _ds_mo=$(clean_entry "$_ds_mo")
            [ -n "$_ds_mo" ] || continue
            case "$_ds_mo" in
                /*) ;;
                *) _ds_note "WARN" "挂载前缀未以 / 开头: $_ds_mo"; _ds_bad=$((_ds_bad + 1)) ;;
            esac
        done < "$_ds_fmo"
    fi

    if [ "$_ds_bad" = "0" ]; then
        echo "结果: 未发现明显问题"
    else
        echo "结果: $_ds_bad 处需要注意（上面 WARN/MISS 行）"
    fi
    return 0
}

# ---- 收紧 /proc/susfs_* 节点权限 ----
# 上游这些节点默认 0777：任何 App 都能读到 "names: susfs_guard_lkm kernelsu"
# 和 "1 (su_sid=… priv_app_sid=…)"，等于把隐藏模块与 AVC 伪装直接告诉检测器。
# 这些节点只有 root（本模块脚本/WebUI）需要读写，统一收成 0600；
# 模块重载/重启后节点会重建，所以每次 apply/load 都要重做一次。
harden_susfs_nodes() {
    _hs_n=0
    _hs_fail=0
    for _hs_f in /proc/susfs_path /proc/susfs_hide_modules /proc/susfs_hide_mounts \
                 /proc/susfs_kstat /proc/susfs_map /proc/susfs_opath \
                 /proc/susfs_open_redirect /proc/susfs_avc_spoof /proc/susfs_enable_log \
                 /proc/susfs_priority_uid; do
        [ -e "$_hs_f" ] || continue
        _hs_m=$(stat -c %a "$_hs_f" 2>/dev/null)
        [ "$_hs_m" = "600" ] && continue
        if chmod 600 "$_hs_f" 2>/dev/null; then
            _hs_n=$((_hs_n + 1))
        else
            _hs_fail=$((_hs_fail + 1))
        fi
    done
    if [ "$_hs_n" -gt 0 ]; then
        echo "[i] 已收紧 $_hs_n 个 /proc/susfs_* 节点权限（0600，普通应用读不到）"
    fi
    [ "$_hs_fail" -gt 0 ] && echo "[!] 有 $_hs_fail 个节点权限收紧失败（内核拒绝 chmod）"
    return 0
}

# ---- 1.3.2 一次性迁移：把老配置里的 avc_spoof=1 关掉 ----
# 1.3.0/1.3.1 出厂默认是 1，而真机实测 avc_spoof=1 会被能读 dmesg 的检测器判
# 「SELinux 审计记录被改写」（危险级）。升级时替用户关一次，只做一次：
# 用哨兵文件记录，之后用户若手动再开，本函数不再动它。
migrate_avc_spoof_132() {
    _ma_sentinel="$STATE/migrated_avc_132"
    [ -e "$_ma_sentinel" ] && return 0
    _ma_cfg="$CONFIG/config.ini"
    [ -f "$_ma_cfg" ] || { : > "$_ma_sentinel" 2>/dev/null; return 0; }
    _ma_v=$(grep -m1 "^avc_spoof=" "$_ma_cfg" 2>/dev/null | cut -d= -f2-)
    if [ "$_ma_v" = "1" ]; then
        if sed -i "s/^avc_spoof=1\\([[:space:]]*\\)$/avc_spoof=0\\1/" "$_ma_cfg" 2>/dev/null \
           && [ "$(grep -m1 '^avc_spoof=' "$_ma_cfg" | cut -d= -f2-)" = "0" ]; then
            echo "[!] 升级兼容：avc_spoof 已由 1 改为 0（1.3.2 起默认关闭）"
            echo "    原因：真机实测 avc_spoof=1 会被能读 dmesg 的检测器判「SELinux 审计被改写」（危险级）"
            echo "    如需恢复：在配置里把 avc_spoof 改回 1 并 apply，本模块不会再自动改它"
        else
            echo "[!] avc_spoof 迁移失败（配置不可写），保持原值；可手动改为 0"
        fi
    fi
    : > "$_ma_sentinel" 2>/dev/null
    return 0
}

# ---- SUSFS 内核日志开关 ----
# 上游 v2.4.0-r9 的 .ko 比旧版多打很多日志（真机实测 dmesg 里 936 行带 susfs_guard_lkm，
# 含 lsm_hook 偏移、list head 地址等）。这些行本身是检测面，默认关掉。
susfs_log_apply() {
    _sl_v=${1:-0}
    _sl_node=/proc/susfs_enable_log
    _sl_param=/sys/module/susfs_guard_lkm/parameters/enable_log
    _sl_done=0
    if [ -w "$_sl_node" ]; then
        printf '%s\n' "$_sl_v" > "$_sl_node" 2>/dev/null && _sl_done=1
    fi
    if [ "$_sl_done" = "0" ] && [ -w "$_sl_param" ]; then
        printf '%s\n' "$_sl_v" > "$_sl_param" 2>/dev/null && _sl_done=1
    fi
    [ "$_sl_done" = "1" ] && return 0
    return 1
}

# ---- 1.3.3：老配置补新键（只追加缺失项，绝不覆盖用户已设的值）----
cfg_ensure_missing_keys() {
    _ck_def="$MODDIR/config/config.ini.default"
    _ck_cfg="$CONFIG/config.ini"
    [ -f "$_ck_def" ] || return 0
    [ -f "$_ck_cfg" ] || return 0
    # 一次读入已有键，避免 33 次 grep fork（省 ~700ms/次 apply）
    _ck_have=" "
    while IFS= read -r _ck_l || [ -n "$_ck_l" ]; do
        _ck_l=${_ck_l%"$_CFG_CR"}
        _ck_l=${_ck_l#"${_ck_l%%[![:space:]]*}"}
        case "$_ck_l" in
            ''|'#'*) continue ;;
            *=*)
                _ck_k=${_ck_l%%=*}
                _ck_k=${_ck_k%"${_ck_k##*[![:space:]]}"}
                [ -n "$_ck_k" ] && _ck_have="$_ck_have$_ck_k "
                ;;
        esac
    done < "$_ck_cfg"
    _ck_added=0
    while IFS= read -r _ck_l || [ -n "$_ck_l" ]; do
        case "$_ck_l" in
            ''|"#"*) continue ;;
            *=*) ;;
            *) continue ;;
        esac
        _ck_k=${_ck_l%%=*}
        case "$_ck_have" in *" $_ck_k "*) continue ;; esac
        if [ -s "$_ck_cfg" ] && [ -n "$(tail -c 1 "$_ck_cfg")" ]; then
            printf '\n' >> "$_ck_cfg" || return 1
        fi
        if printf '%s\n' "$_ck_l" >> "$_ck_cfg" 2>/dev/null; then
            _ck_added=$((_ck_added + 1))
            _ck_have="$_ck_have$_ck_k "
        fi
    done < "$_ck_def"
    [ "$_ck_added" -gt 0 ] && echo "[i] 配置补齐 $_ck_added 个新键（只追加缺失项，已有值不动）"
    return 0
}

# ---- 1.3.3：pstore 为空时的 dmesg 崩溃取证 ----
# 这台机器上 pstore 永远是空的（WARN 不落盘、panic 走 Qualcomm minidump），
# 所以把 dmesg 里的告警上下文存下来，作为唯一可留存的证据。
dmesg_crash_capture() {
    _dc_bin=${DMESG_BIN:-dmesg}
    command -v "$_dc_bin" >/dev/null 2>&1 || return 0
    _dc_pat="cut here|CFI failure|Kernel panic|Internal error|Unable to handle|BUG: "
    _dc_hit=$("$_dc_bin" 2>/dev/null | grep -cE "$_dc_pat")
    case "$_dc_hit" in ''|*[!0-9]*) return 0 ;; esac
    [ "$_dc_hit" = "0" ] && return 0
    _dc_out="$STATE/crash_dmesg.txt"
    {
        printf '# captured %s boot=%s\n' "$(date '+%F %T' 2>/dev/null)" "$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
        "$_dc_bin" 2>/dev/null | grep -E -A40 "$_dc_pat" | head -n 240
    } > "$_dc_out" 2>/dev/null
    echo "[!] dmesg 里有 $_dc_hit 处内核告警，已存 state/crash_dmesg.txt（pstore 为空时这是唯一证据）"
    grep -E "WARNING:|Call trace|^[.*] [a-zA-Z_]+\+" "$_dc_out" 2>/dev/null | head -n 3
    return 0
}

# ---- 1.3.3：loop 规则的节点通道 ----
# 上游 proc 节点原本只认 add/del/clear；fork 补丁 P1 给它加了 add_loop，
# 语义等于 CMD_SUSFS_ADD_SUS_PATH_LOOP（路径不存在时注册 pending，后台重试）。
# 这样在 ksu_susfs 不可用的设备上也能下发 loop 规则，不再退化成普通 sus_path。
susfs_path_loop_node_add() {
    _sln_p=$(susfs_norm_path "${1:-}")
    [ -n "$_sln_p" ] || return 1
    _sln_node=${SUSFS_PATH_NODE:-/proc/susfs_path}
    [ -e "$_sln_node" ] || return 1
    printf 'add_loop %s\n' "$_sln_p" >> "$_sln_node" 2>/dev/null || return 1
    # 回读确认：内核渲染成 path=<p> ...（pending 条目也会出现在列表里）
    susfs_path_node_has "$_sln_p"
}

# ---- 1.3.3：加载自愈守卫 ----
# 在真正 insmod 之前先把「本次尝试」写盘；加载成功才清零。
# 如果 .ko 会让内核直接崩（panic 无从写日志），这条计数就是唯一的证据来源：
# 连续 load_retry_max 次没走到清零 → 下次启动自动 disable，避免无限 bootloop。
load_guard_begin() {
    _lg_max=${load_retry_max:-2}
    case "$_lg_max" in ''|*[!0-9]*) _lg_max=2 ;; esac
    _lg_n=$(cat "$STATE/load_attempts" 2>/dev/null)
    case "$_lg_n" in ''|*[!0-9]*) _lg_n=0 ;; esac
    if [ "$_lg_n" -ge "$_lg_max" ]; then
        : > "$MODDIR/disable" 2>/dev/null
        echo "[!] 已连续 $_lg_n 次加载未成功，自动禁用模块避免循环重启"
        echo "[i] 排查后执行 ctl.sh enable 恢复（会清空计数并删除 disable）"
        return 1
    fi
    printf '%s\n' $((_lg_n + 1)) > "$STATE/load_attempts" 2>/dev/null
    sync 2>/dev/null || true
    return 0
}

load_guard_ok() {
    rm -f "$STATE/load_attempts" 2>/dev/null
}

# ---- 1.3.3：fork LKM 自选开关 ----
# 发行包同时带官方 v2.4.0-r9 与 fork 版（基于 v2.4.0-r9）（含 /proc/susfs_path add_loop）：
#   lib/susfs_guard_lkm-<kmi>.ko        官方，默认使用
#   lib/fork/susfs_guard_lkm-<kmi>.ko   fork，use_fork_lkm=1 时优先
# fork 版加载失败会自动回退官方版，并把原因写进 load.log。
lkm_fork_path() {
    printf '%s' "$MODDIR/lib/fork/susfs_guard_lkm-$1.ko"
}

# 输出最终要加载的 .ko 路径；fork 可用且开关打开时返回 fork 版
lkm_pick_ko() {
    _lp_kmi=$1
    _lp_official="$MODDIR/lib/susfs_guard_lkm-$_lp_kmi.ko"
    _lp_fork=$(lkm_fork_path "$_lp_kmi")
    if [ "${use_fork_lkm:-0}" = "1" ] && [ -s "$_lp_fork" ]; then
        printf '%s' "$_lp_fork"
    else
        printf '%s' "$_lp_official"
    fi
}

# ---- 1.3.3：清理写进 config.ini 的保留键 ----
# force_bl_unlocked 只能由 ctl.sh set_flag 写到 state/ 下（避免被通用配置写入器绕过确认）。
# 早期模板把它放进了 config.ini.default，导致 WebUI 保存整份配置时被校验拒绝：
#   rejected: config: line N: reserved key force_bl_unlocked
cfg_purge_reserved() (
    if [ "${1:-}" != locked ]; then
        lock_acquire "$STATE/apply.lock" 180 200 || return 1
        trap 'lock_release "$STATE/apply.lock"' EXIT
    fi
    _pr_f="$CONFIG/config.ini"
    [ -f "$_pr_f" ] || return 0
    grep -q '^force_bl_unlocked=' "$_pr_f" || return 0
    _pr_state=$(cat "$STATE/force_bl_unlocked" 2>/dev/null) || _pr_state=""
    case "$_pr_state" in
        0|1) ;;
        *) _pr_v=$(cfg_get force_bl_unlocked 0)
           case "$_pr_v" in 0|1) ;; *) _pr_v=0 ;; esac
           set_force_bl "$_pr_v" || return 1 ;;
    esac
    sed '/^force_bl_unlocked=/d' "$_pr_f" > "$_pr_f.migrate.$$" &&
        mv -f "$_pr_f.migrate.$$" "$_pr_f"
)

# Caller holds apply.lock; generic writes do not own the live statistics preference.
cfg_preserve_stats() {
    _ps_value=$(cfg_get anonymous_stats 1)
    case "$_ps_value" in 0|1) ;; *) _ps_value=1 ;; esac
    # 值未变且只有一条精确定义时原地保留，避免 awk 重排改变 config.ini 摘要
    _ps_cnt=0; _ps_exact=0
    while IFS= read -r _ps_l || [ -n "$_ps_l" ]; do
        case "$_ps_l" in
            "anonymous_stats=$_ps_value") _ps_cnt=$((_ps_cnt + 1)); _ps_exact=1 ;;
            *anonymous_stats*=*) _ps_cnt=$((_ps_cnt + 1)) ;;
        esac
    done < "$1" 2>/dev/null
    [ "$_ps_cnt" = "1" ] && [ "$_ps_exact" = "1" ] && return 0
    cfg_stage_key "$1" anonymous_stats "$_ps_value"
}

cfg_stage_key() {
    # 删旧行时容忍等号两侧的空格：只认 "^key=" 的话，"key = 1" 删不掉，
    # 追加后就成了重复键，随后被 validate_config_file 判为 duplicate key。
    awk -v key="$2" -v value="$3" '
        $0 ~ ("^[ \t]*" key "[ \t]*=") { next }
        { print }
        END { print key "=" value }
    ' "$1" > "$1.key.$$" && mv -f "$1.key.$$" "$1"
}

# ---- 应用 UID 检测阻断（SUSFS priority_uid_filter）----
# 官方 v2.4.0-r8+ 与 fork v2.4.0-r8+ LKM 都提供 /proc/susfs_priority_uid（当前随包 v2.4.0-r9）。
# 输入 priority_uid_filter：逗号/空白分隔的包名（空 = 清除内核过滤名单）。
# 返回：0 已处理 / 2 当前 LKM 不支持（不计失败）/ 其它 失败
apply_priority_uid_filter() {
    _pu_raw=${priority_uid_filter:-}
    _pu_node=${PRIORITY_UID_NODE:-/proc/susfs_priority_uid}
    if [ ! -e "$_pu_node" ]; then
        [ -z "$_pu_raw" ] && return 0
        echo "[i] priority_uid_filter 需要 SUSFS LKM v2.4.0-r8+（当前无 $_pu_node），已跳过——不算失败"
        return 2
    fi
    _pu_list=""; _pu_bad=""
    _pu_oldifs=$IFS
    set -f
    IFS=','
    for _pu_tok in $_pu_raw; do
        IFS=$_pu_oldifs
        _pu_tok=$(printf '%s' "$_pu_tok" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        [ -n "$_pu_tok" ] || { IFS=','; continue; }
        case "$_pu_tok" in
            *[!A-Za-z0-9_.-]*|.*|*..*|*.) _pu_bad=$_pu_tok; break ;;
        esac
        if [ "${#_pu_tok}" -gt 255 ]; then _pu_bad=$_pu_tok; break; fi
        case ",$_pu_list," in
            *",$_pu_tok,"*) IFS=','; continue ;;
        esac
        if [ -n "$_pu_list" ]; then _pu_list="$_pu_list,$_pu_tok"; else _pu_list="$_pu_tok"; fi
        IFS=','
    done
    set +f
    IFS=$_pu_oldifs
    if [ -n "$_pu_bad" ]; then
        echo "[!] priority_uid_filter 含非法包名: $_pu_bad"
        return 1
    fi
    _pu_bytes=$(printf '%s' "$_pu_list" | wc -c | tr -d ' ')
    if [ -z "$_pu_list" ]; then
        if ! printf 'clear\n' >> "$_pu_node" 2>/dev/null; then
            echo "[!] priority_uid_filter clear 写入失败"
            return 1
        fi
    elif [ "${_pu_bytes:-0}" -le 480 ]; then
        if ! printf 'cover-set %s\n' "$_pu_list" >> "$_pu_node" 2>/dev/null; then
            echo "[!] priority_uid_filter cover-set 写入失败（内核拒绝，packages.list 可能不可读）"
            return 1
        fi
    else
        # 节点单次写缓冲 512 字节：长名单改为 clear + 逐条 add
        if ! printf 'clear\n' >> "$_pu_node" 2>/dev/null; then
            echo "[!] priority_uid_filter clear 写入失败"
            return 1
        fi
        _pu_oldifs=$IFS; IFS=','
        for _pu_tok in $_pu_list; do
            if ! printf 'add %s\n' "$_pu_tok" >> "$_pu_node" 2>/dev/null; then
                IFS=$_pu_oldifs
                echo "[!] priority_uid_filter add $_pu_tok 失败"
                return 1
            fi
        done
        IFS=$_pu_oldifs
    fi
    _pu_out=$(cat "$_pu_node" 2>/dev/null)
    _pu_apps=$(printf '%s\n' "$_pu_out" | sed -n 's/^apps: //p' | head -n 1)
    _pu_filtered=$(printf '%s\n' "$_pu_out" | sed -n 's/^filtered: \([0-9][0-9]*\).*/\1/p' | head -n 1)
    if [ -z "$_pu_list" ]; then
        if [ "$_pu_apps" != "(none)" ]; then
            echo "[!] priority_uid_filter clear 回读不一致（apps=$_pu_apps）"
            return 1
        fi
        echo "[i] priority_uid_filter 已清空（内核过滤名单为空）"
    else
        if [ "$_pu_apps" != "$_pu_list" ]; then
            echo "[!] priority_uid_filter 回读不一致（got=$_pu_apps）"
            return 1
        fi
        _pu_n=$(printf '%s' "$_pu_list" | tr ',' '\n' | grep -c .)
        echo "[i] priority_uid_filter 已应用: ${_pu_filtered:-?} 个 UID 被过滤（${_pu_n} 个包）"
        [ "${_pu_filtered:-0}" = "0" ] && echo "[i] 名单已写入，但暂未解析到 UID（应用未安装或 packages.list 未更新；包变化后内核会自动重建）"
    fi
    return 0
}

# Experimental fork-only proc view; independent of force_bl_unlocked and Android properties.
# /proc 视图重写层（fork LKM 的 proc_view）。目标值复用 spoof_uname 的伪装值：
# 用户只需要在一处填「我想伪装成哪个内核」，uname 与 /proc 两种读数就保持一致。
# 返回：0 已处理 / 2 当前 LKM 不支持（不计失败）/ 其它 失败
apply_proc_view() {
    _pvw=${proc_view:-0}
    case "$_pvw" in 0|1) ;; *) echo "[!] proc_view must be 0 or 1"; return 1 ;; esac
    _pvd=${PV_PARAM_DIR:-/sys/module/susfs_guard_lkm/parameters}
    if [ ! -e "$_pvd/proc_view" ]; then
        [ "$_pvw" = 0 ] && return 0
        echo "[i] proc_view 需要 fork LKM（当前 LKM 无该参数），已跳过——不算失败"
        return 2
    fi
    if [ "$_pvw" = "1" ]; then
        _pvr=${spoof_uname_release:-}
        _pvv=${spoof_uname_version:-}
        [ "$_pvr" = "default" ] && _pvr=""
        [ "$_pvv" = "default" ] && _pvv=""
        if [ -z "$_pvr" ] && [ -z "$_pvv" ]; then
            echo "[i] proc_view=1 但未配置伪装内核（spoof_uname_release/version 为空），跳过"
            return 0
        fi
        # 只改 /proc 而 uname 仍是真值，等于把「uname 假 / proc 真」换成镜像版，同样不一致
        if [ "${spoof_uname:-0}" != "1" ]; then
            echo "[!] proc_view=1 但 spoof_uname=0：uname 仍是真值，两套读数不一致"
        fi
        # 改写前先把真实内核落盘：仅当尚未记录且当前未伪装时更新，
        # 绝不能在 spoof_uname=1 重复 apply 时用伪装后的 uname -r 覆盖 real_uname.txt。
        if [ ! -s "$STATE/real_uname.txt" ]; then
            save_real_uname
        elif [ "${spoof_uname:-0}" != "1" ] && [ "$(cat "$_pvd/proc_view" 2>/dev/null)" != "1" ]; then
            save_real_uname force
        fi
        # 长度上限与内核 utsname 一致（SUSFS_UNAME_LEN - 1 = 64）：超长时 uname(2) 会截断，
        # 若 /proc 保留更长串反而制造不一致，必须当场报错。
        if [ "${#_pvr}" -gt 64 ] || [ "${#_pvv}" -gt 64 ]; then
            echo "[!] proc_view 目标值过长（release=${#_pvr} version=${#_pvv}，上限 64，与 utsname 一致）"
            return 1
        fi
        # 若已启用且目标值完全一致（例如 set_uname 已自动同步），跳过无谓的 0->重写->1 重载
        _pvcur=$(cat "$_pvd/proc_view" 2>/dev/null)
        case "$_pvcur" in 1|Y|y) _pvcur=1 ;; 0|N|n) _pvcur=0 ;; esac
        if [ "$_pvcur" = "1" ]; then
            _pvcur_rel=$(cat "$_pvd/proc_view_release" 2>/dev/null)
            _pvcur_ver=$(cat "$_pvd/proc_view_version" 2>/dev/null)
            if [ "$_pvcur_rel" = "$_pvr" ] && [ "$_pvcur_ver" = "$_pvv" ]; then
                echo "[i] proc_view 已与目标一致，跳过重复重载"
                return 0
            fi
            # 已开启且目标已变时先关掉再改目标：避免改写线程读到半新半旧的字符串（内核侧 M3）
            printf '%s\n' 0 > "$_pvd/proc_view" 2>/dev/null || true
        fi
        if [ -n "$_pvr" ]; then
            { printf "%s\n" "$_pvr" > "$_pvd/proc_view_release"; } 2>/dev/null || { echo "[!] 写 proc_view_release 失败"; return 1; }
            [ "$(cat "$_pvd/proc_view_release" 2>/dev/null)" = "$_pvr" ] || { echo "[!] proc_view_release 回读不一致（可能被截断）"; return 1; }
        else
            printf '\n' > "$_pvd/proc_view_release" 2>/dev/null || true
        fi
        if [ -n "$_pvv" ]; then
            { printf "%s\n" "$_pvv" > "$_pvd/proc_view_version"; } 2>/dev/null || { echo "[!] 写 proc_view_version 失败"; return 1; }
            [ "$(cat "$_pvd/proc_view_version" 2>/dev/null)" = "$_pvv" ] || { echo "[!] proc_view_version 回读不一致"; return 1; }
        else
            printf '\n' > "$_pvd/proc_view_version" 2>/dev/null || true
        fi
    fi
    if [ "$_pvw" = "0" ]; then
        # 必须真正 write 换行（: > 是 O_TRUNC，sysfs 不会调用 store 回调）
        printf '\n' > "$_pvd/proc_view_release" 2>/dev/null || true
        printf '\n' > "$_pvd/proc_view_version" 2>/dev/null || true
    fi
    if ! { printf "%s\n" "$_pvw" > "$_pvd/proc_view"; } 2>/dev/null; then
        echo "[!] proc_view 写入失败；请求未生效"
        return 1
    fi
    _pvgot=$(cat "$_pvd/proc_view" 2>/dev/null)
    case "$_pvgot" in 1|Y|y) _pvgot=1 ;; 0|N|n) _pvgot=0 ;; esac
    [ "$_pvgot" = "$_pvw" ] || { echo "[!] proc_view 回读不匹配（got=$_pvgot）"; return 1; }
    if [ "$_pvw" = "1" ]; then
        _pvst=$(cat "$_pvd/proc_view_status" 2>/dev/null)
        case "$_pvst" in
            *"osrelease=1"*) echo "[i] proc_view 已启用：/proc/version 与 osrelease 均显示伪装内核" ;;
            *"osrelease=0"*) echo "[!] proc_view 已启用，但 osrelease 视图未挂上（内核无该符号）：只有 /proc/version 生效" ;;
            *)               echo "[i] proc_view 已启用" ;;
        esac
    fi
    return 0
}

apply_kernel_bl_hide() {
    _bh_want=${kernel_bl_hide:-0}
    case "$_bh_want" in 0|1) ;; *) echo "[!] kernel_bl_hide must be 0 or 1"; return 1 ;; esac
    _bh_param=/sys/module/susfs_guard_lkm/parameters/kernel_bl_hide
    if [ ! -e "$_bh_param" ]; then
        [ "$_bh_want" = 0 ] && return 0
        # 返回 2 = 功能不被当前 LKM 支持（官方 LKM 没有这个参数），不是「规则下发失败」。
        # 线上 1.3.3 实测：用户开着这个开关但跑官方 LKM，apply 被判 partial 并上报
        # 「2 条规则下发失败」，实际是功能未启用，容易误判成模块坏了。
        echo "[i] kernel_bl_hide 需要 fork LKM（当前 LKM 无该参数），已跳过——不算失败"
        return 2
    fi
    if ! { printf '%s\n' "$_bh_want" > "$_bh_param"; } 2>/dev/null; then
        echo "[!] kernel_bl_hide 写入失败；请求未生效"
        return 1
    fi
    _bh_got=$(cat "$_bh_param" 2>/dev/null)
    case "$_bh_got" in Y|y|1) _bh_got=1 ;; N|n|0) _bh_got=0 ;; esac
    if [ "$_bh_got" != "$_bh_want" ]; then
        echo "[!] kernel_bl_hide 回读不匹配"
        return 1
    fi
    echo "[i] kernel_bl_hide=$_bh_got（全局 proc 视图，不改变真实 BL/硬件证明）"
    return 0
}

# Property-area rewrite (fork-only LKM layer). /proc/cmdline and device-tree are generated on
# every read, so proc hooks reach them; properties are served from the page cache of
# /dev/__properties__/*, which only the LKM can reach. Target values live in
# config/prop_spoof.conf (flat key = value); a missing file keeps the LKM defaults.
# 目标值文件：缺失时按注释模板创建。文件里的键决定"改成什么"，config.ini 里的 prop_spoof
# 决定"要不要改"——两者分开，恢复默认配置时不会把用户填的目标值一起清掉。
prop_targets_seed() {
    _pt="$CONFIG/prop_spoof.conf"
    [ -f "$_pt" ] && return 0
    mkdir -p "$CONFIG" 2>/dev/null
    cat > "$_pt" 2>/dev/null <<'EOF'
# 属性区重写的目标值（key = value）；缺键 = 该属性保持原值（fail-open）。
# 值必须与 keystore 层实际签发的证书一致，否则属性与申请对不上。
# verifiedbootstate   = green
# flash.locked        = 1
# vbmeta.device_state = locked
# partition_verified  = 1
# vbmeta.digest       = <sha256，对应 KeyDescription.verifiedBootHash>
# security_patch      = <YYYY-MM-DD>
# vendor_patch        = <YYYY-MM-DD>
# boot_patch          = <YYYY-MM-DD>
# manufacturer        = <OEM>
EOF
    return 0
}

apply_prop_spoof() {
    prop_targets_seed
    _ps_want=${prop_spoof:-0}
    case "$_ps_want" in 0|1) ;; *) echo "[!] prop_spoof must be 0 or 1"; return 1 ;; esac
    _ps_param=/sys/module/susfs_guard_lkm/parameters/prop_spoof
    if [ ! -e "$_ps_param" ]; then
        [ "$_ps_want" = 0 ] && return 0
        # 同 apply_kernel_bl_hide：返回 2 表示功能不被当前 LKM 支持，不计入规则失败
        echo "[i] prop_spoof 需要 fork LKM（当前 LKM 无该参数），已跳过——不算失败"
        return 2
    fi
    if ! { printf '%s\n' "$_ps_want" > "$_ps_param"; } 2>/dev/null; then
        echo "[!] prop_spoof 写入失败；请求未生效"
        return 1
    fi
    _ps_got=$(cat "$_ps_param" 2>/dev/null)
    case "$_ps_got" in Y|y|1) _ps_got=1 ;; N|n|0) _ps_got=0 ;; esac
    if [ "$_ps_got" != "$_ps_want" ]; then
        echo "[!] prop_spoof 回读不匹配"
        return 1
    fi
    if [ "$_ps_got" = 1 ]; then
        _ps_cnt=$(sed -n 's/^records=//p' /sys/module/susfs_guard_lkm/parameters/prop_spoof_status 2>/dev/null)
        echo "[i] prop_spoof=1（属性区重写 ${_ps_cnt:-0} 条；不改变真实 BL/硬件证明）"
    else
        echo "[i] prop_spoof=0"
    fi
    return 0
}

# LKM 掉线看护：KernelSU / APatch（boot-completed.sh）与 Magisk（service.sh）共用。
# 带 PID+启动 tick+cmdline 身份校验防止 PID 复用误判，并在退出/禁用/卸载时干净收尾。
_wd_identity() {
    case "${1:-}" in ''|*[!0-9]*|0|1) return 1 ;; esac
    [ -r "/proc/$1/stat" ] || return 1
    tr '\000' '\n' < "/proc/$1/cmdline" 2>/dev/null | grep -Fxq "susfs-watch:$MODDIR" || return 1
    # 先剥离 "(comm) " 再取第 20 列 starttime，防止 comm 含空格造成列错位
    _wd_ticks=$(sed 's/^.*) //' "/proc/$1/stat" 2>/dev/null | awk '{print $20}')
    case "$_wd_ticks" in ''|*[!0-9]*) return 1 ;; esac
    printf '%s:%s' "$1" "$_wd_ticks"
}

_wd_owned() {
    _wd_record=$(cat "$STATE/watchdog.pid" 2>/dev/null) || return 1
    _wd_owner=${_wd_record%%:*}
    [ -n "$_wd_record" ] && [ "$(_wd_identity "$_wd_owner")" = "$_wd_record" ]
}

stop_lkm_watchdog() {
    if _wd_owned; then
        kill -TERM "$_wd_owner" 2>/dev/null || :
    fi
    rm -f "$STATE/watchdog.pid" 2>/dev/null
}

_wd_run() {
    _wd_min=$1
    _wd_self=$(_wd_identity "$$") || exit 1
    _wd_sleep=""
    trap 'if [ -n "$_wd_sleep" ]; then kill "$_wd_sleep" 2>/dev/null; wait "$_wd_sleep" 2>/dev/null; fi; exit 0' TERM INT
    _wd_n=0
    while :; do
        sleep $((_wd_min * 60)) 2>/dev/null &
        _wd_sleep=$!
        wait "$_wd_sleep" 2>/dev/null || exit 0
        _wd_sleep=""
        [ "$(cat "$STATE/watchdog.pid" 2>/dev/null)" = "$_wd_self" ] || exit 0
        boot_gate_ok || exit 0
        [ ! -f "$STATE/autoload_paused" ] || exit 0
        [ "$(cfg_get auto_load 1 2>/dev/null)" = "1" ] || exit 0
        _wd_cur=$(cfg_get watchdog_minutes 0 2>/dev/null)
        case "$_wd_cur" in ''|*[!0-9]*) exit 0 ;; esac
        [ "$_wd_cur" -gt 0 ] 2>/dev/null || exit 0
        _wd_n=$((_wd_n + 1))
        if [ ! -d /sys/module/susfs_guard_lkm ] && [ ! -e /proc/susfs_path ]; then
            echo "[!] $(now_stamp) LKM 不在（第 $_wd_n 次检查），尝试重载" >> "$MODDIR/apply.log" 2>/dev/null
            AUTOLOAD=1 sh "$MODDIR/apply.sh" >> "$MODDIR/apply.log" 2>&1 || true
        fi
    done
}

start_lkm_watchdog() {
    _wd_min=${1:-0}
    case "$_wd_min" in ''|*[!0-9]*) return 0 ;; esac
    [ "$_wd_min" -gt 0 ] 2>/dev/null || return 0
    mkdir -p "$STATE" 2>/dev/null || return 1
    _wd_owned && return 0
    sh -c 'MODDIR=$1; . "$MODDIR/common.sh"; _wd_run "$2"' "susfs-watch:$MODDIR" "$MODDIR" "$_wd_min" </dev/null >/dev/null 2>&1 &
    _wd_new=$!
    _wd_id=$(_wd_identity "$_wd_new") || { sleep 1; _wd_id=$(_wd_identity "$_wd_new") || return 1; }
    _wd_tmp="$STATE/watchdog.pid.tmp.$$"
    printf '%s\n' "$_wd_id" > "$_wd_tmp" 2>/dev/null && mv -f "$_wd_tmp" "$STATE/watchdog.pid" 2>/dev/null || rm -f "$_wd_tmp" 2>/dev/null
    return 0
}
