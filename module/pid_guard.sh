#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Optional PID guard bundled with the SUSFS manager.
# $1 is the KMI selected by load.sh (e.g. android15-6.6); do not guess.
# 幂等：enabled=1 且已加载时只补隐藏；enabled=0 时主动卸载（不必重启）。
# 本脚本的失败只写 state/pid_guard.status 与 load.log，不动 state/fail_count：
# 可选的 PID 隐藏失败不应该触发 SUSFS 自动加载暂停。
# 无路径调用（sh pid_guard.sh）时 ${0%/*} 会退化成脚本名，这里兜底到模块目录
case "$0" in
    */*) MODDIR=${0%/*} ;;
    *) MODDIR=/data/adb/modules/susfs_allinone ;;
esac
MODNAME=generic_pid_guard
CONF="$MODDIR/config/pid_guard.conf"
STATE="$MODDIR/state"
LOG="$MODDIR/load.log"
# 设备默认路径；PG_* 只是离线测试替换缝，设备上不会设置
SYS_MOD=${PG_SYS_MOD:-/sys/module}
HIDE_LIST=${PG_HIDE_LIST:-/proc/susfs_hide_modules}
KSUD=${PG_KSUD:-/data/adb/ksu/bin/ksud}

mkdir -p "$STATE" 2>/dev/null

log() {
    if [ -f "$LOG" ]; then
        _pg_lsz=$(wc -c < "$LOG" 2>/dev/null | tr -d ' ')
        case "$_pg_lsz" in ''|*[!0-9]*) _pg_lsz=0 ;; esac
        if [ "$_pg_lsz" -gt 65536 ]; then
            _pg_ltmp="$LOG.tmp.$$"
            tr -d '\0' < "$LOG" 2>/dev/null | tail -n 250 > "$_pg_ltmp" 2>/dev/null && mv -f "$_pg_ltmp" "$LOG" 2>/dev/null || rm -f "$_pg_ltmp" 2>/dev/null
        fi
    fi
    printf '[%s] %s\n' "$(now_stamp)" "$1" >> "$LOG" 2>/dev/null
}
# 本脚本不 source common.sh（保持独立可测），时间戳逻辑与 common.sh 的 now_stamp 一致：
# 开机早期 RTC 未同步时 date 会给出 1970-xx-xx，日志里改用开机时长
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
loaded() { [ -d "$SYS_MOD/$MODNAME" ]; }
# 用 size-mtime 做指纹：比 cksum|awk 少一次 fork，pid_guard 在开机关键路径上
conf_hash() { cksum "$CONF" 2>/dev/null | awk '{print $1 "-" $2}'; }

# 规则命中多少个进程（只读 /proc，纯观测）：让 status 有可核对的事实。
# 优化点：单次 grep + awk 扫 /proc/[0-9]*/status（零逐进程 fork，实测千余进程 ~0.5s，
# 以前逐进程 cat+stat 超过 20s 会被外层 timeout 截断），结果缓存 30 秒。
_pg_mono_sec() {
    _pm_up=$(cut -d' ' -f1 /proc/uptime 2>/dev/null | cut -d. -f1)
    case "$_pm_up" in
        ''|*[!0-9]*) date +%s 2>/dev/null ;;
        *) printf '%s' "$_pm_up" ;;
    esac
}
count_matched() {
    _cm_cache="$STATE/pid_guard.matched"
    _cm_cur_bid=$(cat "${PG_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}" 2>/dev/null)
    if [ -s "$_cm_cache" ]; then
        read -r _cm_n _cm_ts _cm_bid 2>/dev/null < "$_cm_cache"
        case "$_cm_n$_cm_ts" in
            ''|*[!0-9]*) ;;
            *)
                _cm_now=$(_pg_mono_sec)
                case "$_cm_now" in
                    ''|*[!0-9]*) ;;
                    *)
                        if [ -n "$_cm_bid" ] && [ "$_cm_bid" = "$_cm_cur_bid" ] \
                           && [ "$_cm_now" -ge "$_cm_ts" ] && [ $((_cm_now - _cm_ts)) -lt 30 ]; then
                            echo "$_cm_n"; return 0
                        fi
                        ;;
                esac
                ;;
        esac
    fi
    _cm_proc=${PG_PROC:-/proc}
    _cm_n=0
    if [ -d "$_cm_proc" ]; then
        _cm_n=$(grep -h -E '^(Name|Uid):' "$_cm_proc"/[0-9]*/status 2>/dev/null \
            | awk -v uids="$UIDS" -v comms="$COMMS" -v excs="$EXCLUDES" '
                BEGIN {
                    ne = split(excs, ea, ",")
                    for (i = 1; i <= ne; i++) if (ea[i] != "") ex[ea[i]] = 1
                    nc = split(comms, ca, ",")
                    nu = split(uids, ua, ",")
                    for (i = 1; i <= nu; i++) {
                        if (ua[i] == "") continue
                        if (index(ua[i], "-")) {
                            split(ua[i], r, "-")
                            ulo[i] = r[1] + 0; uhi[i] = r[2] + 0
                        } else {
                            ulo[i] = ua[i] + 0; uhi[i] = ua[i] + 0
                        }
                    }
                    cnt = 0; comm = ""
                }
                /^Name:\t/ {
                    comm = substr($0, 7)
                    next
                }
                /^Name:/ {
                    comm = $0
                    sub(/^Name:[ \t]*/, "", comm)
                    next
                }
                /^Uid:/ {
                    uid = $2 + 0
                    if (comm == "" || (comm in ex)) { comm = ""; next }
                    hit = 0
                    for (i = 1; i <= nc; i++) {
                        p = ca[i]; if (p == "") continue
                        l = length(p)
                        if (substr(p, l, 1) == "*") {
                            if (l > 1 && substr(comm, 1, l - 1) == substr(p, 1, l - 1)) { hit = 1; break }
                        } else if (comm == p) {
                            hit = 1; break
                        }
                    }
                    if (!hit) {
                        for (i = 1; i <= nu; i++) {
                            if (ua[i] == "") continue
                            if (uid >= ulo[i] && uid <= uhi[i]) { hit = 1; break }
                        }
                    }
                    if (hit) cnt++
                    comm = ""
                }
                END { print cnt + 0 }
            ' 2>/dev/null)
        case "$_cm_n" in ''|*[!0-9]*) _cm_n=0 ;; esac
    fi
    printf '%s %s %s\n' "$_cm_n" "$(_pg_mono_sec)" "$_cm_cur_bid" > "$_cm_cache" 2>/dev/null
    echo "$_cm_n"
}
write_status() {
    {
        echo "result=$1"
        echo "kmi=${2:-}"
        echo "short=${3:-}"
        echo "rc=${4:-0}"
        [ -n "${5:-}" ] && echo "matched=${5}"
        [ -n "${6:-}" ] && echo "backend=${6}"
        echo "ts=$(now_stamp)"
    } > "$STATE/pid_guard.status" 2>/dev/null
}

# /proc/modules 里可见时补一条隐藏，与 hide_modules.txt 同一条内核接口
hide_self() {
    [ -e "$HIDE_LIST" ] || return 0
    grep -qw -- "$MODNAME" "$HIDE_LIST" 2>/dev/null && return 0
    if echo "add $MODNAME" > "$HIDE_LIST" 2>/dev/null; then
        log "[+] hide_module $MODNAME"
    else
        log "[=] hide_module $MODNAME (失败)"
    fi
}

unhide_self() {
    [ -e "$HIDE_LIST" ] || return 0
    grep -qw -- "$MODNAME" "$HIDE_LIST" 2>/dev/null || return 0
    echo "del $MODNAME" > "$HIDE_LIST" 2>/dev/null && log "[-] hide_module $MODNAME 已移除"
}

unload() {
    # 无操作时不写日志：load.sh 与 apply.sh 都会调用本脚本，
    # 每次启动会打印两遍同一行，看着像重复卸载
    loaded || { write_status skipped "" "" 0; return 0; }
    if command -v rmmod >/dev/null 2>&1 && rmmod "$MODNAME" >/dev/null 2>&1; then
        log "[-] pid_guard 已卸载（rmmod）"
        rm -f "$STATE/pid_guard.matched" 2>/dev/null
        rm -f "$STATE/pid_guard.conf_hash" 2>/dev/null
        unhide_self
        write_status unloaded
        return 0
    fi
    if [ -x "$KSUD" ] && "$KSUD" rmmod "$MODNAME" >/dev/null 2>&1; then
        log "[-] pid_guard 已卸载（ksud rmmod）"
        rm -f "$STATE/pid_guard.matched" 2>/dev/null
        rm -f "$STATE/pid_guard.conf_hash" 2>/dev/null
        unhide_self
        write_status unloaded
        return 0
    fi
    if [ -z "${PG_KSUD:-}" ] && [ -x /data/adb/ksud ] && /data/adb/ksud rmmod "$MODNAME" >/dev/null 2>&1; then
        log "[-] pid_guard 已卸载（/data/adb/ksud rmmod）"
        rm -f "$STATE/pid_guard.matched" 2>/dev/null
        rm -f "$STATE/pid_guard.conf_hash" 2>/dev/null
        unhide_self
        write_status unloaded
        return 0
    fi
    log "[!] pid_guard 卸载失败（enabled=0 但模块仍驻留，重启后不再加载）"
    write_status unload_failed "" "" 1
    return 1
}

# 配置只按固定键读取，**绝不 source**：
# 历史实现 `. "$CONF"` 会把 $(...)/; 当 shell 执行（root），且值里一个空格就按 POSIX
# 赋值规则把整个字段截断成空——insmod 仍成功、状态仍 ok，功能静默消失。
# conf_get 已上移到 common.sh；本脚本刻意不 source common.sh（保持独立可测），
# 所以这里留一个本地实现兜底，只有在独立运行时才生效。
command -v conf_get >/dev/null 2>&1 || conf_get() {
    grep -m1 "^$1=" "$CONF" 2>/dev/null | cut -d= -f2- | tr -d '\r'
}

PG_BAD=""
pg_reject() { PG_BAD=$1; }

# 允许字符：字母数字与 _,.:/@+- ；comm 额外允许 * 但只能作后缀
pg_value_ok() {
    case "$1" in
        *[!A-Za-z0-9_,.:/@+*-]*) return 1 ;;
        *,|,*|*,,*|*" "*) return 1 ;;
    esac
    return 0
}

# 兼容 Android 32 位 mksh：4294967295 会溢出成 -1，改用去前导 0 + 定长字典序比较
_pg_u32_le() {
    _ua=$1; _ub=$2
    while [ "${#_ua}" -gt 1 ] && [ "${_ua#0}" != "$_ua" ]; do _ua=${_ua#0}; done
    while [ "${#_ub}" -gt 1 ] && [ "${_ub#0}" != "$_ub" ]; do _ub=${_ub#0}; done
    [ "${#_ua}" -lt "${#_ub}" ] && return 0
    [ "${#_ua}" -gt "${#_ub}" ] && return 1
    [ "$_ua" = "$_ub" ] && return 0
    awk -v a="$_ua" -v b="$_ub" 'BEGIN { exit (("" a) <= ("" b) ? 0 : 1) }'
}

# UID 只接受数字或数字-数字（99000 / 99000-99999），lo <= hi <= 4294967295，最多 16 项
pg_uids_ok() {
    [ -n "$1" ] || return 0
    _pr=$1
    _puc=0
    while :; do
        case "$_pr" in
            *,*) _pt=${_pr%%,*}; _pr=${_pr#*,} ;;
            *) _pt=$_pr; _pr="" ;;
        esac
        _puc=$((_puc + 1))
        [ "$_puc" -le 16 ] || return 1
        case "$_pt" in
            ''|*[!0-9-]*|*-*-*|-*|*-) return 1 ;;
            *-*)
                _pulo=${_pt%%-*}; _puhi=${_pt#*-}
                _pg_u32_le "$_pulo" 4294967295 || return 1
                _pg_u32_le "$_puhi" 4294967295 || return 1
                _pg_u32_le "$_pulo" "$_puhi" || return 1
                ;;
            *)
                _pg_u32_le "$_pt" 4294967295 || return 1
                ;;
        esac
        [ -n "$_pr" ] || break
    done
    return 0
}

# comm 通配只允许尾部一个 *，且前缀须至少 4 字符、含至少 3 个字母数字、非泛用前缀
# （与 pid_guard_ctl.sh / 内核 parse_list 保持同一套规则）
pg_comms_wildcard_ok() {
    [ -n "$1" ] || return 0
    _pw_r=$1
    while :; do
        case "$_pw_r" in
            *,*) _pw_t=${_pw_r%%,*}; _pw_r=${_pw_r#*,} ;;
            *) _pw_t=$_pw_r; _pw_r="" ;;
        esac
        case "$_pw_t" in
            *'*'*)
                case "$_pw_t" in
                    *'*') ;;
                    *) return 1 ;;
                esac
                _pw_rest=${_pw_t%'*'}
                case "$_pw_rest" in
                    ''|*'*'*) return 1 ;;
                esac
                [ "${#_pw_rest}" -ge 4 ] && [ "${#_pw_rest}" -lt 16 ] || return 2
                _pw_alnum=$(printf '%s' "$_pw_rest" | tr -cd 'A-Za-z0-9')
                [ "${#_pw_alnum}" -ge 3 ] || return 2
                _pw_base=$(printf '%s' "$_pw_rest" | tr 'A-Z' 'a-z')
                while :; do
                    case "$_pw_base" in
                        *[._/:-]) _pw_base=${_pw_base%?} ;;
                        *) break ;;
                    esac
                done
                case "$_pw_base" in
                    com|org|net|app|android|system|vendor|zygote|kworker|init|binder|media|thread|surface)
                        return 2 ;;
                esac
                ;;
        esac
        [ -n "$_pw_r" ] || break
    done
    return 0
}

[ -f "$CONF" ] || exit 0

ENABLED=$(conf_get enabled)
UIDS=$(conf_get target_uids)
COMMS=$(conf_get target_comms)
EXCLUDES=$(conf_get exclude_comms)
BACKEND_MODE=$(conf_get backend_mode)
[ -n "$BACKEND_MODE" ] || BACKEND_MODE=auto
case "$ENABLED" in 1) ;; *) ENABLED=0 ;; esac

# 关闭态不要求目标非空：出厂默认就是 enabled=0 + 空目标，不能每次都报配置被拒绝
if [ "$ENABLED" != "1" ]; then
    rm -f "$STATE/pid_guard.loading" "$STATE/pid_guard.paused" 2>/dev/null
    unload || exit 1
    exit 0
fi

pg_value_ok "$UIDS"     || pg_reject "target_uids 含非法字符/空项/空格"
pg_uids_ok "$UIDS"      || pg_reject "target_uids 只能是数字或 数字-数字"
pg_value_ok "$COMMS"    || pg_reject "target_comms 含非法字符/空项/空格"
pg_value_ok "$EXCLUDES" || pg_reject "exclude_comms 含非法字符/空项/空格"
case "$BACKEND_MODE" in
    auto|fp|kretprobe) ;;
    *) pg_reject "backend_mode 只能是 auto / fp / kretprobe" ;;
esac
case "$UIDS$EXCLUDES" in *'*'*) pg_reject "UID/排除项不允许 *" ;; esac
case ",$COMMS," in
    *",*,"*|*",**,"*) pg_reject "目标 comm 的 * 只能作后缀，不能是裸 *" ;;
esac
pg_comms_wildcard_ok "$COMMS"; _pg_wrc=$?
case "$_pg_wrc" in
    0) ;;
    1) pg_reject "目标 comm 的 * 只能出现在末尾（前缀匹配）" ;;
    2) pg_reject "目标 comm 通配前缀过宽（至少 4 字符、含 3 个字母数字，且不能用 com./android 等泛用前缀）" ;;
esac
[ -n "$UIDS$COMMS" ] || pg_reject "target_uids 与 target_comms 不能同时为空"

if [ -n "$PG_BAD" ]; then
    log "[!] pid_guard 配置被拒绝：$PG_BAD（本次不加载，修好保存后自动重试）"
    write_status bad_conf "" "" 2
    exit 0
fi

KMI_FULL=${1:-}
case "$KMI_FULL" in
    android12-5.10|android13-5.10|android13-5.15|android14-5.15|android14-6.1|android15-6.6|android16-6.12|android17-6.18) ;;
    *)
        if [ -n "$KMI_FULL" ]; then
            log "pid_guard: unsupported KMI $KMI_FULL"
            write_status no_ko "$KMI_FULL" "" 0
            exit 0
        fi
        # 未传入完整 KMI 时，优先复用 kmi.sh 的 select_kmi（含 5.10/5.15 SDK 消歧），
        # 绝不跨 Android 大版本混用 KO（如把 android13-5.15 装进 android14-5.15）
        _pg_rel=$(sed -n 's/^release=//p' "$STATE/real_uname.txt" 2>/dev/null | head -n 1)
        [ -n "$_pg_rel" ] || _pg_rel=$(uname -r 2>/dev/null)
        if [ -f "$MODDIR/kmi.sh" ] && [ -f "$MODDIR/kmis" ] && [ -n "$_pg_rel" ]; then
            . "$MODDIR/kmi.sh"
            KMI_FULL=$(select_kmi "$_pg_rel" "$MODDIR" 2>/dev/null || true)
        fi
        ;;
esac
SHORT=""
case "$KMI_FULL" in
    android12-5.10|android13-5.10) SHORT=5.10 ;;
    android13-5.15|android14-5.15) SHORT=5.15 ;;
    android14-6.1) SHORT=6.1 ;;
    android15-6.6) SHORT=6.6 ;;
    android16-6.12) SHORT=6.12 ;;
    android17-6.18) SHORT=6.18 ;;
esac
# 全 KMI 统一默认 auto：优先 FP Hook（sys_call_table），不兼容时自动回退 kretprobe。
# （Vivo 5.10 实测：FP Hook 稳定运行，强行切换 kretprobe 反而触发崩溃。）
KO=""
[ -n "$KMI_FULL" ] && KO="$MODDIR/lib/pid_guard/$KMI_FULL/generic_pid_guard.ko"
if [ -z "$KO" ] || [ ! -f "$KO" ]; then
    log "pid_guard: no ko for KMI ${KMI_FULL:-unknown} (${SHORT:-unknown})"
    write_status no_ko "$KMI_FULL" "$SHORT" 0
    exit 0
fi

# 独立防崩溃循环守卫：上次自动/手动加载后未完成启动（boot_id 已变更），本次暂停自动加载。
BOOT_ID_FILE=${PG_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}
_pg_boot_id=$(cat "$BOOT_ID_FILE" 2>/dev/null)
_pg_loading="$STATE/pid_guard.loading"
_pg_paused="$STATE/pid_guard.paused"
if [ "${PG_MANUAL:-0}" = "1" ]; then
    rm -f "$_pg_paused" "$_pg_loading" 2>/dev/null
else
    if [ -f "$_pg_paused" ]; then
        log "[!] pid_guard 已因疑似崩溃暂停自动加载（在 WebUI 手动重载或关闭后重新开启可恢复）"
        write_status paused "$KMI_FULL" "$SHORT" 0
        exit 0
    fi
    if [ -f "$_pg_loading" ]; then
        _pg_prev_bid=$(cat "$_pg_loading" 2>/dev/null)
        if [ -n "$_pg_prev_bid" ] && [ "$_pg_prev_bid" != "$_pg_boot_id" ]; then
            : > "$_pg_paused" 2>/dev/null
            rm -f "$_pg_loading" 2>/dev/null
            log "[!] pid_guard 上次加载（boot=$_pg_prev_bid）后未完成启动，疑似引起崩溃，已暂停自动加载"
            write_status paused "$KMI_FULL" "$SHORT" 0
            exit 0
        fi
    fi
fi

HASH=$(conf_hash)
PREV=$(cat "$STATE/pid_guard.conf_hash" 2>/dev/null)
if loaded && [ -n "$HASH" ] && [ "$HASH" = "$PREV" ]; then
    hide_self
    _pg_be=$(cat "$SYS_MOD/$MODNAME/parameters/backend" 2>/dev/null || true)
    write_status ok "$KMI_FULL" "$SHORT" 0 "$(count_matched)" "$_pg_be"
    exit 0
fi
if loaded; then
    # 参数改了就按新参数重载：否则 UID/comm 变更要等重启才生效
    rm -f "$STATE/pid_guard.matched" 2>/dev/null
    if ! unload; then
        log "[!] pid_guard 参数已变更但卸载失败，暂时沿用旧参数"
        write_status stale "$KMI_FULL" "$SHORT" 1
        exit 1
    fi
fi

# 优先使用 ksud insmod（依次查找 /data/adb/ksu/bin/ksud、/data/adb/ksud、PATH）；
# 无 ksud 时（Magisk/APatch 或早期 boot 尚未建符号链接）回退系统 insmod，不再直接跳过。
PG_LOADER=""
if [ -x "$KSUD" ]; then
    PG_LOADER="ksud"
else
    if [ -z "${PG_KSUD:-}" ] && [ -x /data/adb/ksud ]; then
        KSUD=/data/adb/ksud
        PG_LOADER="ksud"
    else
        _alt=$(command -v ksud 2>/dev/null)
        if [ -n "$_alt" ] && [ -x "$_alt" ]; then
            KSUD=$_alt
            PG_LOADER="ksud"
        elif [ -z "${PG_KSUD:-}" ] && command -v insmod >/dev/null 2>&1; then
            PG_LOADER="insmod"
        fi
    fi
fi
if [ -z "$PG_LOADER" ]; then
    log "[=] pid_guard 跳过：当前环境无 ksud / insmod，状态记为 unsupported"
    write_status unsupported "$KMI_FULL" "$SHORT" 0
    exit 0
fi

# insmod 前落守卫标记；若随后内核 panic 复位，下次启动会因 boot_id 变化自动暂停加载。
if [ -n "$_pg_boot_id" ]; then
    printf '%s\n' "$_pg_boot_id" > "$_pg_loading" 2>/dev/null
fi

if [ "$PG_LOADER" = "ksud" ]; then
    "$KSUD" insmod "$KO" \
      target_uids="$UIDS" \
      target_comms="$COMMS" \
      exclude_comms="$EXCLUDES" \
      backend_mode="$BACKEND_MODE" >> "$LOG" 2>&1
    rc=$?
else
    insmod "$KO" \
      target_uids="$UIDS" \
      target_comms="$COMMS" \
      exclude_comms="$EXCLUDES" \
      backend_mode="$BACKEND_MODE" >> "$LOG" 2>&1
    rc=$?
fi
if [ "$rc" -ne 0 ] || ! loaded; then
    log "[!] pid_guard insmod 失败 rc=$rc（SUSFS 规则不受影响）"
    rm -f "$STATE/pid_guard.conf_hash" "$_pg_loading" 2>/dev/null
    write_status failed "$KMI_FULL" "$SHORT" "$rc"
    exit 1
fi
echo "$HASH" > "$STATE/pid_guard.conf_hash" 2>/dev/null
_pg_be=$(cat "$SYS_MOD/$MODNAME/parameters/backend" 2>/dev/null || true)
# 不用 ksud 的原话：ksud insmod 自己会输出「Loaded kernel module: <path>」，
# 再打一遍日志里就是两行一模一样的内容
log "[i] pid_guard 已加载（KMI $KMI_FULL，backend=${_pg_be:-unknown}，mode=$BACKEND_MODE，参数已生效）"
hide_self
# 先写 ok 再统计命中进程数：避免开机高负载 /proc 扫描被外层 timeout 截断导致 status 停在旧值
write_status ok "$KMI_FULL" "$SHORT" 0 "" "$_pg_be"
write_status ok "$KMI_FULL" "$SHORT" 0 "$(count_matched)" "$_pg_be"
exit 0
