#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# WebUI 后端：只接受白名单命令，所有操作以 root 身份执行。
# 模块路径必须固定：不允许调用方用环境变量把配置写到模块目录以外
MODDIR=/data/adb/modules/susfs_allinone
CONFIG=$MODDIR/config
STATE=$MODDIR/state
. "$MODDIR/common.sh"

get_prop() {
    grep "^$1=" "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2-
}

valid_b64() {
    case "$1" in
        *[!A-Za-z0-9+/=]*) return 1 ;;
        *) return 0 ;;
    esac
}

# Probe PID Guard 的状态字段：status 与 pid_guard_bundle 共用，避免两处逻辑漂移
pg_status_fields() {
    # 全部用内建读取：原来这里是 3 次 grep|cut（配置）+ 2 次 grep -qw（/proc）
    # + 1 次 grep|cut（状态文件），共 7 个进程，是 status 里除探测之外最大的一块。
    _PG_EN=0
    _PG_UIDS=""
    _PG_COMMS=""
    if [ -f "$CONFIG/pid_guard.conf" ]; then
        while IFS='=' read -r _k _v; do
            _v=${_v%"$_CFG_CR"}
            case "$_k" in
                enabled) _PG_EN=$_v ;;
                target_uids) _PG_UIDS=$_v ;;
                target_comms) _PG_COMMS=$_v ;;
            esac
        done < "$CONFIG/pid_guard.conf"
    fi
    case "$_PG_EN" in 0|1) ;; *) _PG_EN=0 ;; esac
    _PG_LOADED=0
    [ -d /sys/module/generic_pid_guard ] && _PG_LOADED=1
    _PG_VISIBLE=0
    if [ -r /proc/modules ]; then
        while read -r _m _rest; do
            [ "$_m" = "generic_pid_guard" ] && { _PG_VISIBLE=1; break; }
        done < /proc/modules
    fi
    _PG_HIDDEN=0
    # 只有真的加载了才算「已隐藏」：卸载后残留的名字不该让页面显示已隐藏
    if [ "$_PG_LOADED" = "1" ]; then
        hide_list_has generic_pid_guard && _PG_HIDDEN=1
    fi
    _PG_RES=""
    _PG_BE=""
    if [ -f "$STATE/pid_guard.status" ]; then
        while IFS='=' read -r _k _v; do
            case "$_k" in
                result) _PG_RES=$_v ;;
                backend) _PG_BE=$_v ;;
            esac
        done < "$STATE/pid_guard.status"
    fi
    if [ "$_PG_LOADED" = "1" ] && [ -r /sys/module/generic_pid_guard/parameters/backend ]; then
        read -r _PG_BE 2>/dev/null < /sys/module/generic_pid_guard/parameters/backend
    fi
    printf 'pid_guard_enabled=%s\n' "$_PG_EN"
    printf 'pid_guard_loaded=%s\n' "$_PG_LOADED"
    printf 'pid_guard_visible=%s\n' "$_PG_VISIBLE"
    printf 'pid_guard_hidden=%s\n' "$_PG_HIDDEN"
    printf 'pid_guard_result=%s\n' "${_PG_RES:-unknown}"
    printf 'pid_guard_backend=%s\n' "${_PG_BE:-}"
    printf 'pid_guard_uids=%s\n' "$_PG_UIDS"
    printf 'pid_guard_comms=%s\n' "$_PG_COMMS"
    # 规则命中多少个进程（0 = 规则没匹配到任何进程，通常说明配置写错了）
    printf 'pid_guard_matched=%s\n' "$(sed -n 's/^matched=//p' "$STATE/pid_guard.status" 2>/dev/null | head -n 1)"
}

# status 的探测缓存：同一 boot 内只算一次。
# 这些探测每项要起一个进程（ksu_susfs / getprop / 内核日志 / config.gz），
# status 每次刷新都重算的话，光是进程创建就 1.5s。
# ksu_susfs 的版本指纹按 size+mtime 参与，换二进制自动失效。
_st_probe_signature() {
    _sig_bid=""
    read -r _sig_bid  2>/dev/null < /proc/sys/kernel/random/boot_id
    _sig_bin=""
    _sig_bin_path=$(select_susfs_bin_fast 2>/dev/null)
    if [ -n "$_sig_bin_path" ] && [ -x "$_sig_bin_path" ]; then
        _sig_bin=$(stat -c '%s-%Y' "$_sig_bin_path" 2>/dev/null)
    fi
    # LKM 是否已装载必须参与签名：先看状态、后加载 LKM 的用户，
    # 若沿用旧签名会一直拿到 ksu_bin=incompatible（audit M1b）
    _sig_lkm=0
    [ -d /sys/module/susfs_guard_lkm ] && _sig_lkm=1
    _sig_mn=$(cfg_get manager_name "" 2>/dev/null)
    printf '%s|%s|%s|%s' "$_sig_bid" "$_sig_bin" "$_sig_lkm" "$_sig_mn"
}

_st_probe_refresh() {
    # 每 boot 仅跑一次并写入 .probe_cache；用 select_susfs_bin 以便旧管理器 CLI 时如实指向内置新版
    _BIN=$(select_susfs_bin 2>/dev/null)
    [ -n "$_BIN" ] || _BIN=$(select_susfs_bin_fast 2>/dev/null)
    _VARIANT=""
    _VERSION=""
    _BIN_OK=0
    if [ -n "$_BIN" ] && [ -x "$_BIN" ]; then
        # version 与 variant 各要几百毫秒（每次起一个进程读内核侧信息），并行跑
        _tmpv="$STATE/.binver.$$"
        _tmpa="$STATE/.binvar.$$"
        mkdir -p "$STATE" 2>/dev/null
        "$_BIN" show version >"$_tmpv" 2>/dev/null &
        _pidv=$!
        _pida=""
        if [ -d /sys/module/susfs_guard_lkm ]; then
            "$_BIN" show variant >"$_tmpa" 2>/dev/null &
            _pida=$!
        fi
        wait "$_pidv" 2>/dev/null && _BIN_OK=1
        [ -n "$_pida" ] && wait "$_pida" 2>/dev/null
        [ -s "$_tmpv" ] && read -r _VERSION 2>/dev/null < "$_tmpv"
        [ -s "$_tmpa" ] && read -r _VARIANT 2>/dev/null < "$_tmpa"
        rm -f "$_tmpv" "$_tmpa" 2>/dev/null
    fi
    if kernelpatch_present; then _KP=1; else _KP=0; fi
    _IID=$(install_id 2>/dev/null)
    _SE=$(getenforce 2>/dev/null)
    _RM=$(ksu_branch 2>/dev/null)
    _BL=$(bootloader_state 2>/dev/null)
    _KPS=$(kernelpatch_kernel_state 2>/dev/null)
    _KPV=$(kernelpatch_kernel_version 2>/dev/null)
    _CKSU=$(kernel_config_get CONFIG_KSU 2>/dev/null)
    _CKSUSFS=$(kernel_config_get CONFIG_KSU_SUSFS 2>/dev/null)
    _pc_tmp="$STATE/.probe_cache.$$"
    {
        printf 'sig=%s' "$(_st_probe_signature)"
        printf '%s' "
bin=$_BIN
bin_ok=$_BIN_OK
variant=$_VARIANT
version=$_VERSION
kp=$_KP
iid=$_IID
se=$_SE
rm=$_RM
bl=$_BL
kps=$_KPS
kpv=$_KPV
cksu=$_CKSU
cksusfs=$_CKSUSFS
"
        printf 'ok=1\n'
    } > "$_pc_tmp" 2>/dev/null && mv -f "$_pc_tmp" "$STATE/.probe_cache" 2>/dev/null || rm -f "$_pc_tmp" 2>/dev/null
}

# 读缓存到 _P_*；返回值 0 表示命中
_st_probe_load() {
    _pc="$STATE/.probe_cache"
    [ -f "$_pc" ] || return 1
    _want=$(_st_probe_signature)
    _have=""
    read -r _first  2>/dev/null < "$_pc"
    case "$_first" in sig=*) _have=${_first#sig=} ;; esac
    [ "$_have" = "$_want" ] || return 1
    _P_BIN=""; _P_BIN_OK=0; _P_VARIANT=""; _P_VERSION=""
    _P_KP=0; _P_IID=""; _P_SE=""; _P_RM=""; _P_BL=""; _P_KPS=""; _P_KPV=""
    _P_CKSU=""; _P_CKSUSFS=""
    _P_OK=0
    while IFS='=' read -r _k _v; do
        case "$_k" in
            bin) _P_BIN=$_v ;;
            bin_ok) _P_BIN_OK=$_v ;;
            variant) _P_VARIANT=$_v ;;
            version) _P_VERSION=$_v ;;
            kp) _P_KP=$_v ;;
            iid) _P_IID=$_v ;;
            se) _P_SE=$_v ;;
            rm) _P_RM=$_v ;;
            bl) _P_BL=$_v ;;
            kps) _P_KPS=$_v ;;
            kpv) _P_KPV=$_v ;;
            cksu) _P_CKSU=$_v ;;
            cksusfs) _P_CKSUSFS=$_v ;;
            ok) _P_OK=$_v ;;
        esac
    done < "$_pc"
    # 半写/被截断的缓存不能当命中：否则整个 boot 都会用空值（audit M3）
    [ "$_P_OK" = "1" ] || return 1
    return 0
}

status() {
    REL=$(real_kernel_release 2>/dev/null)
    [ -n "$REL" ] || REL=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
    KMI=unknown
    if [ -f "$MODDIR/kmi.sh" ] && [ -n "$REL" ]; then
        . "$MODDIR/kmi.sh"
        KMI=$(select_kmi "$REL" "$MODDIR" 2>/dev/null) || KMI=unknown
    fi

    _susfs_detect
    SUSFS_KIND=$_SUSFS_KIND
    PRESENT=0
    [ "$SUSFS_KIND" != "none" ] && PRESENT=1
    LKM_PRESENT=0
    [ "$SUSFS_KIND" = "lkm" ] && LKM_PRESENT=1

    # 一键探测：命中缓存就不起任何进程；未命中才重算一次（每 boot 一次）
    if ! _st_probe_load; then
        _st_probe_refresh
        _st_probe_load || true
    fi
    BIN=$_P_BIN

    VARIANT=$_P_VARIANT
    VERSION=$_P_VERSION
    _BIN_OK=$_P_BIN_OK

    # 活动二进制存在但跑不起来时，回退到模块自带备份：
    # 1.2.7 的 select_susfs_bin 就是这么做的（bin/ksu_susfs_good 存在的意义），
    # 只用 fast 选择器会停在坏的那支，导致 ksu_bin=incompatible、版本号为空。
    if [ "$_BIN_OK" = "0" ] && [ "$LKM_PRESENT" = "1" ]; then
        _bk=$(find_susfs_backup 2>/dev/null)
        if [ -n "$_bk" ] && [ "$_bk" != "$BIN" ] && [ -x "$_bk" ]; then
            if _vb=$("$_bk" show version 2>/dev/null); then
                BIN=$_bk
                VERSION=$_vb
                _BIN_OK=1
                VARIANT=$("$_bk" show variant 2>/dev/null)
            fi
        fi
    fi

    # 规则数：原先 grep|grep|sed|awk|sort|wc 六段管线要起 6 个进程，改成一次读 + 内建判重
    RULES=0
    if [ -r /proc/susfs_path ]; then
        _seen_rules=" "
        # 1.3.3：必须先整体快照再逐行解析。seq_file 节点用「一行一次 read()」的方式读取时
        # 会在第一条 path 之后提前 EOF（POSIX sh 的 read 按字节读），导致规则数被算成 1。
        _snap="$STATE/.node_snapshot"
        mkdir -p "$STATE" 2>/dev/null
        cat /proc/susfs_path > "$_snap" 2>/dev/null
        while read -r _line; do
            case "$_line" in path=*) ;; *) continue ;; esac
            case "$_line" in *"[ours:"*) continue ;; esac
            _p=${_line#path=}
            _p=${_p%% *}
            case "$_seen_rules" in *" $_p "*) continue ;; esac
            _seen_rules="$_seen_rules$_p "
            RULES=$((RULES + 1))
        done < "$_snap"
        rm -f "$_snap" 2>/dev/null
    fi
    HIDE=0
    hide_list_has kernelsu && HIDE=1
    MARKER=0
    marker_exists && MARKER=1

    auto_load=1
    cfg_ensure 2>/dev/null
    cfg_load 2>/dev/null
    AUTOLOAD=${auto_load:-1}
    [ -f "$MODDIR/disable_autoload" ] && AUTOLOAD=0

    KSSTAT=missing
    if [ -n "$BIN" ] && [ -x "$BIN" ]; then
        if [ "$PRESENT" = "1" ]; then
            [ "$_BIN_OK" = "1" ] && KSSTAT=ok || KSSTAT=incompatible
        else
            KSSTAT=ok
        fi
    fi
    FAILS=""
    read -r FAILS 2>/dev/null < "$MODDIR/state/fail_count"
    FAILS=${FAILS:-0}
    # 状态字段必须是数字：文件被写坏时不能把垃圾串原样塞进 status 协议
    case "$FAILS" in
        ""|*[!0-9]*) FAILS=0 ;;
    esac
    # 跟随实际会加载的候选（官方 / fork）：以前固定统计官方包，lkm_source=fork 时大小对不上
    LSIZE=$(stat -c %s "$(lkm_pick_ko "$KMI")" 2>/dev/null)
    case "$LSIZE" in
        "") LSIZE=$(stat -c %s "$MODDIR/lib/susfs_guard_lkm-$KMI.ko" 2>/dev/null) ;;
    esac
    LSIZE=${LSIZE:-0}

    _prop_version=""
    _prop_desc=""
    if [ -r "$MODDIR/module.prop" ]; then
        while IFS='=' read -r _pk _pv; do
            case "$_pk" in
                version) _prop_version=$_pv ;;
                description) _prop_desc=$_pv ;;
            esac
        done < "$MODDIR/module.prop"
    fi
    printf 'module_version=%s\n' "$_prop_version"
    printf 'install_id=%s\n' "$_P_IID"
    printf 'description=%s\n' "$_prop_desc"
    printf 'kernel=%s\n' "$REL"
    printf 'kmi=%s\n' "$KMI"
    _requested=official
    [ "${use_fork_lkm:-0}" = "1" ] && _requested=fork
    _actual=none
    if [ "$SUSFS_KIND" = builtin ]; then
        _actual=builtin
    elif [ "$SUSFS_KIND" = lkm ]; then
        _actual=unknown
        _source_boot=$(cat "$STATE/lkm_source.boot" 2>/dev/null)
        if [ "$_source_boot" = "$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)" ]; then
            _source=$(cat "$STATE/lkm_source" 2>/dev/null)
            case "$_source" in official|fork) _actual=$_source ;; esac
        fi
    fi
    printf 'lkm_source=%s\n' "$_actual"
    printf 'lkm_source_requested=%s\n' "$_requested"
    printf 'lkm_present=%s\n' "$LKM_PRESENT"
    printf 'susfs_kernel=%s\n' "$SUSFS_KIND"
    printf 'lkm_variant=%s\n' "$VARIANT"
    printf 'lkm_version=%s\n' "$VERSION"
    printf 'rules=%s\n' "$RULES"
    printf 'hide_kernelsu=%s\n' "$HIDE"
    printf 'marker=%s\n' "$MARKER"
    printf 'auto_load=%s\n' "$AUTOLOAD"
    printf 'root_manager=%s\n' "$_P_RM"
    printf 'ksu_bin=%s\n' "$KSSTAT"
    printf 'ksu_bin_path=%s\n' "$BIN"
    printf 'selinux=%s\n' "$_P_SE"
    printf 'fail_count=%s\n' "$FAILS"
    _AF=""
    read -r _AF 2>/dev/null < "$STATE/apply_fails"
    _AF=${_AF:-0}
    case "$_AF" in ''|*[!0-9]*) _AF=0 ;; esac
    printf 'apply_fails=%s\n' "$_AF"

    pg_status_fields
    _KP=$_P_KP
    # 两个字段语义区分开（audit-legacy m8）：此前它们取同一个值，等于白给两个字段
    printf 'kernelpatch=%s\n' "$_P_KPS"
    printf 'apatch_userland=%s\n' "$_KP"
    printf 'kernelpatch_kernel=%s\n' "$_P_KPS"
    printf 'kernelpatch_version=%s\n' "$_P_KPV"
    # coexist_mode 说的是「内核里真的同时有 KernelPatch」，
    # 光凭 APatch userland 存在（可能是换过管理器的残留）不足以判定（audit-legacy m8）
    if [ "$_KP" = "1" ] && [ "$_P_KPS" = "1" ]; then
        printf 'coexist_mode=apatch\n'
    else
        printf 'coexist_mode=none\n'
    fi
    printf 'allow_lkm=%s\n' "$([ -f "$CONFIG/allow_lkm_on_kernelpatch" ] && echo 1 || echo 0)"
    printf 'config_ksu=%s\n' "$_P_CKSU"
    printf 'config_ksu_susfs=%s\n' "$_P_CKSUSFS"
    _AR=""
    read -r _AR  2>/dev/null < "$STATE/apply_result"
    # 本次开机没 apply 过就别报上次的结果（audit M4）：apply_result_boot 记的是产生它的 boot_id
    _ARB=""
    read -r _ARB  2>/dev/null < "$STATE/apply_result_boot"
    _CURBID=""
    read -r _CURBID  2>/dev/null < /proc/sys/kernel/random/boot_id
    if [ -n "$_AR" ] && [ -n "$_ARB" ] && [ -n "$_CURBID" ] && [ "$_ARB" != "$_CURBID" ]; then
        printf 'apply_result=stale:%s\n' "$_AR"
    else
        printf 'apply_result=%s\n' "${_AR:-not_tested}"
    fi
    if [ -f "$STATE/boot_stage_completed" ]; then
        _bst=""
        read -r _bst  2>/dev/null < "$STATE/boot_stage_completed"
        printf 'boot_stage_completed=%s\n' "$_bst"
    else
        printf 'boot_stage_completed=no\n'
    fi
    printf 'backend_kind=%s\n' "$SUSFS_KIND"
    if [ "$SUSFS_KIND" = "builtin" ]; then printf 'backend_interface_detected=1\n'; else printf 'backend_interface_detected=0\n'; fi
    # 这两个字段以前是写死的占位值（1.2.2 起），于是 LKM 已经加载成功、符号全部解析
    # 通过的机器上，页面照样显示「ABI 未验证 / 效果未验证」——用户无从判断到底行不行。
    _st_bl=$(cat /sys/module/susfs_guard_lkm/parameters/kernel_bl_hide_status 2>/dev/null)
    _st_pp=$(cat /sys/module/susfs_guard_lkm/parameters/prop_spoof_status 2>/dev/null)
    printf 'abi_match=%s\n' "$(abi_match_state "$SUSFS_KIND" "$LKM_PRESENT")"
    printf 'effect_verified=%s\n' "$(effect_verified_state "$SUSFS_KIND" "$_PG_HIDDEN" "$_st_bl" "$_st_pp")"
    case "$KSSTAT" in
        ok) printf 'tool_query=ok\n' ;;
        incompatible) printf 'tool_query=incompatible\n' ;;
        *) printf 'tool_query=missing\n' ;;
    esac
    if pstore_crash_suspect; then
        printf 'crash_evidence=observed\n'
    elif _cr_fc=$(pstore_crash_foreign) && [ -n "$_cr_fc" ]; then
        printf 'crash_evidence=foreign:%s\n' "$_cr_fc"
    elif pstore_crash_unknown; then
        printf 'crash_evidence=unknown\n'
    elif [ -d /sys/fs/pstore ]; then
        printf 'crash_evidence=not_observed\n'
    else
        printf 'crash_evidence=unavailable\n'
    fi
    printf 'lkm_size=%s\n' "$LSIZE"
    if autoload_paused; then printf 'autoload=paused\n'; else printf 'autoload=ok\n'; fi
    if cap_ok sus_mount; then printf 'sus_mount=ok\n'; else printf 'sus_mount=unsupported\n'; fi
    if cap_ok try_umount; then printf 'try_umount=ok\n'; else printf 'try_umount=unsupported\n'; fi
    printf 'bootloader=%s\n' "$_P_BL"
    printf 'force_bl_unlocked=%s\n' "$(cfg_force_bl)"
    # 校验结果超过 60 秒视为陈旧，重算一次（只写本地状态文件）
    _age=999
    if [ -f "$STATE/.cache.idx" ]; then
        _now=$(date +%s 2>/dev/null); _mt=$(stat -c %Y "$STATE/.cache.idx" 2>/dev/null)
        case "$_now$_mt" in *[!0-9]*) _age=999 ;; *) [ -n "$_now" ] && [ -n "$_mt" ] && _age=$((_now - _mt)) ;; esac
    fi
    [ "$_age" -gt 60 ] && _cf_run >/dev/null 2>&1 || true
    printf 'proc_view_requested=%s\n' "${proc_view:-0}"
    printf 'proc_view_runtime=%s\n' "$(cat "${PV_PARAM_DIR:-/sys/module/susfs_guard_lkm/parameters}/proc_view_status" 2>/dev/null | sed -n 's/.*enabled=\([0-9]*\).*/\1/p')"
    printf 'integrity=%s\n' "$(_cf_state)"
    # WebUI 的隐私开关读这个字段（此前 49 个字段里没有它 → 界面永远显示"开"）；复用 cfg_load 结果省去 4 次文件重读
    printf 'kernel_bl_hide_requested=%s\n' "${kernel_bl_hide:-0}"
    printf 'kernel_bl_hide_status=%s\n' "${_st_bl:-unsupported}"
    printf 'prop_spoof_requested=%s\n' "${prop_spoof:-0}"
    printf 'prop_spoof_status=%s\n' "${_st_pp:-unsupported}"
    printf 'anonymous_stats=%s\n' "${anonymous_stats:-1}"
}

# 校验 config 文件：只允许注释、空行与 KEY=VALUE；值必须是紧凑 token。
# 成功返回 0；失败把原因打到 stdout 并返回 1。
validate_config_file() {
    _vf=$1
    _bad=""
    _ln=0
    _seen=""
    while IFS= read -r _line || [ -n "$_line" ]; do
        _ln=$((_ln + 1))
        case "$_line" in
            ""|"#"*) continue ;;
        esac
        case "$_line" in
            [A-Za-z_]*=*) ;;
            *) _bad="line $_ln: not KEY=VALUE"; break ;;
        esac
        _key=${_line%%=*}
        _val=${_line#*=}
        # 拒绝重复键：cfg_get 取最后一个、WebUI 也取最后一个，但重复键本身就是配置错误
        case " $_seen " in
            *" $_key "*) _bad="line $_ln: duplicate key $_key"; break ;;
        esac
        _seen="$_seen $_key"
        case "$_key" in
            *[!A-Za-z0-9_]*) _bad="line $_ln: bad key"; break ;;
        esac
        case "$_key" in
            PATH|LD_PRELOAD|LD_LIBRARY_PATH|IFS|ENV|BASH_ENV|PS4|SHELLOPTS|BASHOPTS|CDPATH|GLOBIGNORE|MODDIR|MODPATH|CONFIG|STATE|LOG|BIN|SUSFS_BIN|REL|KMI|FORCE_KMI|force_bl_unlocked)
                _bad="line $_ln: reserved key $_key"; break ;;
        esac
        case "$_key" in
            # cmdline 值天然含空格；只放行空白与普通字符，元字符仍然拒绝
            fake_cmdline_value|spoof_uname_version)
                # 允许空白；引号/反斜杠仍然拒绝（uname 版本串形如 "#1 SMP PREEMPT"）
                case "$_val" in
                    *\"*|*"'"*|*\\*) _bad="line $_ln: quote or backslash in value"; break ;;
                esac
                ;;
            *)
                # 只有 fake_cmdline_value / spoof_uname_version 允许含 '#'（uname 版本串形如 "#1 SMP PREEMPT"）
                case "$_val" in
                    *'#'*) _bad="line $_ln: shell metacharacter in value"; break ;;
                esac
                case "$_val" in
                    *[[:space:]]*) _bad="line $_ln: whitespace in value"; break ;;
                    *\"*|*"'"*|*\\*) _bad="line $_ln: quote or backslash in value"; break ;;
                esac
                ;;
        esac
        case "$_val" in
            *[\`\$\;\&\|\<\>\(\)\{\}\!\?\~\*]*|*\[*|*\]*)
                _bad="line $_ln: shell metacharacter in value"; break ;;
        esac
        # 合法字符但值域不对（auto_load=garbage）：放在字符/空白/引号检查之后，
        # 保证原有的报错优先级与文案不变。未知键仍原样放行。
        # 布尔键：只接受 0/1
        case "$_key" in
            auto_load|anonymous_stats|hide_sus_mnts|avc_spoof|kernel_bl_hide|prop_spoof|skip_legit_mounts|auto_try_umount|skip_detection_paths|hide_vendor_sepolicy|vold_isolation|hide_ksu_loop|hide_revanced|hide_custom_rom|hide_compat_matrix|hide_gapps|hide_scene|hide_dex2oat|fake_cmdline|spoof_uname|susfs_log|use_fork_lkm|coexist_force_load|proc_view)
                case "$_val" in
                    0|1) ;;
                    *) _bad="line $_ln: $_key must be 0 or 1"; break ;;
                esac
                ;;
            # replace_rules 是三值枚举，不是布尔：0=只追加 1=只撤本模块 2=整表清空。
            # 上一版把它误放进布尔白名单，选「整表清空」后保存被拒（WebUI 报
            # "replace_rules must be 0 or 1"），用户看到的是「开关保存后又自己关回去」。
            replace_rules)
                case "$_val" in
                    0|1|2) ;;
                    *) _bad="line $_ln: replace_rules must be 0, 1 or 2"; break ;;
                esac
                ;;
        esac
    done < "$_vf"
    if [ -n "$_bad" ]; then
        echo "$_bad"
        return 1
    fi
    sh -n "$_vf" 2>/dev/null || { echo "shell syntax error"; return 1; }
    return 0
}

case "$1" in
    status)
        status
        ;;
    install_id)
        install_id
        ;;
    report_install)
        report_install
        ;;
    kmiinfo)
        kmiinfo
        echo "--- real ---"
        if [ -f "$STATE/real_uname.txt" ]; then
            grep -E "^(release|version|saved_at)=" "$STATE/real_uname.txt"
        else
            echo "real_uname=未记录"
        fi
        echo "--- install ---"
        if [ -f "$MODDIR/install_kmi.txt" ]; then
            grep -vE "^(#|$)" "$MODDIR/install_kmi.txt"
        else
            echo "install_record=无（安装时已自动匹配）"
        fi
        ;;
    restore_uname)
        restore_real_uname
        ;;
    resume_autoload)
        resume_autoload
        ;;
    fork)
        # 1.3.3：切换官方 / fork 版 LKM（改配置，下次加载生效）
        case "${2:-}" in
            0|off) _fv=0 ;;
            1|on)  _fv=1 ;;
            *) echo "用法: ctl.sh fork 0|1"; exit 2 ;;
        esac
        lock_acquire "$STATE/apply.lock" 180 200 || { echo "apply busy"; exit 1; }
        trap 'lock_release "$STATE/apply.lock"' EXIT
        cfg_ensure
        [ -f "$CONFIG/config.ini" ] || { echo "missing config"; exit 1; }
        # 打开 fork 前必须确认本机 KMI 真的有对应文件：否则写进 1 之后加载会静默回退官方，
        # 用户以为在用 fork，属性层/内核 BL 视图这类只在 fork 版里的功能却整体缺席。
        if [ "$_fv" = "1" ]; then
            # select_kmi 定义在 kmi.sh，别的调用点都是显式 source 的：漏了它会静默拿到空值
            [ -f "$MODDIR/kmi.sh" ] && . "$MODDIR/kmi.sh" 2>/dev/null
            _fk_rel=$(real_kernel_release 2>/dev/null) || _fk_rel=""
            if [ -n "$_fk_rel" ]; then
                _fk_kmi=$(select_kmi "$_fk_rel" "$MODDIR" 2>/dev/null) || _fk_kmi=""
            else
                _fk_kmi=""
            fi
            if [ -z "$_fk_kmi" ] || [ ! -s "$MODDIR/lib/fork/susfs_guard_lkm-$_fk_kmi.ko" ]; then
                echo "[!] 本机没有对应的 fork 版 LKM，未写入 use_fork_lkm"
                echo "    内核实名: ${_fk_rel:-未知}"
                echo "    匹配 KMI: ${_fk_kmi:-未匹配}"
                echo "    需要文件: lib/fork/susfs_guard_lkm-${_fk_kmi:-<kmi>}.ko"
                echo "[i] 当前可用 fork 版："
                ls "$MODDIR/lib/fork" 2>/dev/null | sed 's/^/    /'
                exit 1
            fi
        fi
        cfg_stage_key "$CONFIG/config.ini" use_fork_lkm "$_fv" || { echo "write failed"; exit 1; }
        [ "$(cfg_get use_fork_lkm)" = "$_fv" ] || { echo "verify failed"; exit 1; }
        echo "use_fork_lkm=$_fv 已写入（已加载的内核不热切换；重启后下次实际插入生效）"
        if [ "$_fv" = "1" ]; then
            echo "[i] fork 版清单："
            ls "$MODDIR/lib/fork" 2>/dev/null | sed 's/^/    /'
            echo "[i] 说明：加载失败会自动回退官方版，不会失去 SUSFS"
        fi
        exit 0
        ;;
    enable)
        # 1.3.3：解除加载失败自愈守卫留下的禁用状态
        rm -f "$MODDIR/disable" "$STATE/load_attempts" 2>/dev/null
        echo "已解除禁用（disable 与加载计数已清除），执行 ctl.sh load 重新加载"
        exit 0
        ;;
    compat)
        compat_check
        exit 0
        ;;
    diag)
        diag_tooling
        exit 0
        ;;
    caps)
        caps_refresh
        cat "$STATE/$CAPS_FILE_NAME" 2>/dev/null
        exit 0
        ;;
    rescan_scene)
        _cf_gate || { echo "文件与发布包不一致，拒绝执行"; exit 1; }
        # 立即重扫 /dev 下的 Scene 痕迹目录（名字随机，按内容特征识别）；兼容 NODE_ONLY 后端
        BIN=$(select_susfs_bin 2>/dev/null) || BIN=""
        if [ -z "$BIN" ] && ! susfs_node_ready; then
            echo "no ksu_susfs"
            exit 1
        fi
        _rs_n=0
        for _rs_f in /dev/*/scene_mode_category; do
            [ -e "$_rs_f" ] || continue
            _rs_d=${_rs_f%/scene_mode_category}
            if susfs_path_node_has "$_rs_d"; then
                echo "exists $_rs_d"
            elif susfs_path_add "$_rs_d"; then
                record_our_path "$_rs_d"
                echo "hidden $_rs_d"
                _rs_n=$((_rs_n + 1))
            else
                echo "failed $_rs_d"
            fi
            if ! susfs_path_node_has "$_rs_f"; then
                susfs_path_add "$_rs_f" && record_our_path "$_rs_f"
            fi
        done
        if [ "$_rs_n" = "0" ]; then
            echo "none"
        fi
        exit 0
        ;;
    preset_paths)
        # 输出候选隐藏路径：path<TAB>是否存在<TAB>是否已在 sus_path 里
        # 前端只展示「存在」的项，已加入的置灰
        _cur="$CONFIG/sus_path.txt"
        _rules=" "
        if [ -f "$_cur" ]; then
            while IFS= read -r _rl; do
                case "$_rl" in ''|'#'*) continue ;; esac
                _rules="$_rules$_rl "
            done < "$_cur"
        fi
        for _p in /data/adb/ksu /data/adb/ap /data/adb/magisk /data/adb/modules \
                  /data/adb/ksu/bin /data/adb/ap/bin \
                  /data/adb/ksu/susfs4ksu /data/adb/ap/susfs4ksu /data/adb/susfs4ksu \
                  /data/adb/ksu/modules /data/adb/ap/modules \
                  /data/adb/post-fs-data.d /data/adb/service.d \
                  /data/swap_config.conf \
                  /data/local/stryker /data/local/tmp/luckys \
                  /data/local/tmp/HyperCeiler /data/local/tmp/simpleHook \
                  /data/local/tmp/resetprop \
                  /data/adb/mount_mask /data/adb/mount_mark \
                  /data/local/tmp/mount_mask /data/local/tmp/mount_mark \
                  /data/local/tmp/brevent \
                  /data/local/tmp/AppRetention /data/local/AppRetention; do
            _ex=0
            if [ -e "$_p" ]; then _ex=1; fi
            _in=0
            case "$_rules" in *" $_p "*) _in=1 ;; esac
            printf '%s\t%s\t%s\n' "$_p" "$_ex" "$_in"
        done
        # Scene 痕迹目录名随机，不放进预设（用「隐藏 Scene 痕迹」开关 + 重扫处理）
        ;;
    detect_self)
        # 自检：应用层扫描器（Duck Detector 之类）能看到的、可能归到本模块的痕迹。
        # 用来对账「报告里哪条是本模块的、哪条是 root 管理器/ROM 的」。
        echo "# 本模块暴露面自检 $(now_stamp)"
        printf 'module_version=%s\n' "$(cfg_get_prop version 2>/dev/null || sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null)"
        if [ -f "$MODDIR/kmi.sh" ]; then
            . "$MODDIR/kmi.sh"
            _ds_rel=$(real_kernel_release 2>/dev/null)
            [ -n "$_ds_rel" ] || _ds_rel=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
            printf 'kmi=%s\n' "$(select_kmi "$_ds_rel" "$MODDIR" 2>/dev/null)"
        else
            printf 'kmi=\n'
        fi
        # /proc/modules：hide_modules 生效时本模块与 kernelsu 都不该出现
        if grep -q "susfs_guard_lkm" /proc/modules 2>/dev/null; then
            printf 'proc_modules_susfs=visible\n'
        else
            printf 'proc_modules_susfs=hidden\n'
        fi
        if grep -qi "kernelsu\|kernelsu_next\|ksu" /proc/modules 2>/dev/null; then
            printf 'proc_modules_ksu=visible\n'
        else
            printf 'proc_modules_ksu=hidden\n'
        fi
        # kallsyms：只给计数，符号名无法被本模块清除（属 root 管理器/内核侧）
        printf 'kallsyms_ksu=%s\n' "$(awk '$3 ~ /^__?ksu_/ {c++} END{print c+0}' /proc/kallsyms 2>/dev/null)"
        printf 'kallsyms_susfs=%s\n' "$(awk '$3 ~ /^susfs_/ {c++} END{print c+0}' /proc/kallsyms 2>/dev/null)"
        # uname：可被 spoof_uname 改写，扫描器读 uname 时看不到真实串
        printf 'uname_release=%s\n' "$(cat /proc/sys/kernel/osrelease 2>/dev/null)"
        printf 'spoof_uname=%s\n' "$(cfg_get spoof_uname 0)"
        printf 'spoof_uname_value=%s\n' "$(cfg_get spoof_uname_release "")"
        # 隐藏面：sus_path 规则数（用 POSIX [[:space:]]，toybox grep -E 不支持 \s）、/data/adb 是否在规则表里
        printf 'sus_path_rules=%s\n' "$(grep -cvE '^[[:space:]]*(#|$)' "$CONFIG/sus_path.txt" 2>/dev/null || echo 0)"
        if grep -Eq '^[[:space:]]*/data/adb/*[[:space:]]*(#.*)?$' "$CONFIG/sus_path.txt" 2>/dev/null; then
            printf 'hides_data_adb=yes\n'
        else
            printf 'hides_data_adb=no\n'
        fi
        printf 'hide_kernelsu=%s\n' "$(hide_list_has kernelsu && echo 1 || echo 0)"
        printf 'note=%s\n' "kallsyms 计数属内核/root 管理器侧，本模块无法清除；netlink MAC/邻居泄漏属 ROM SELinux 策略"
        exit 0
        ;;
    guard_status)
        if autoload_paused; then
            echo "autoload=paused"
            if [ -f "$STATE/boot_guard" ]; then
                grep -E "^(kmi|at)=" "$STATE/boot_guard"
            fi
        else
            echo "autoload=ok"
        fi
        exit 0
        ;;
    list_kmis)
        . "$MODDIR/kmi.sh"
        list_kmis "$MODDIR"
        ;;
    loadstatus)
        _rel=$(real_kernel_release 2>/dev/null)
        [ -n "$_rel" ] || _rel=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
        echo "osrelease=$_rel"
        if susfs_kernel_ready; then
            echo "lkm=1"
            echo "kernel=$(susfs_kernel_kind)"
            echo "result=ok"
        else
            echo "lkm=0"
            if log_read_clean "$MODDIR/load.log" | grep -q "load skip"; then
                echo "result=nomatch"
            elif log_read_clean "$MODDIR/load.log" | grep -qE "susfs_insmod 失败|insmod .*失败|缺少 .* 的 LKM"; then
                echo "result=insmod_failed"
            else
                echo "result=not_loaded"
            fi
        fi
        echo "fail_count=$(cat "$STATE/fail_count" 2>/dev/null || echo 0)"
        _r=$(log_read_clean "$MODDIR/load.log" | grep -E "未能匹配内核|susfs_insmod 失败|缺少 .* 的 LKM|无法读取内核版本|safe mode" | tail -1)
        echo "reason=$_r"
        _last=$(log_read_clean "$MODDIR/load.log" | grep -n "=== SUSFS 管理器 load" | tail -1 | cut -d: -f1)
        if [ -n "$_last" ]; then
            echo "--- lastrun ---"
            log_read_clean "$MODDIR/load.log" | tail -n +"$_last" | head -n 10
        fi
        ;;
    load)
        sh "$MODDIR/load.sh" manual
        _lrc=$?
        if [ "$_lrc" = "0" ] || susfs_kernel_ready; then
            sh "$MODDIR/apply.sh"
            _arc=$?
        else
            _arc=$_lrc
        fi
        # 与 action.sh 一致：只有 apply 真正成功才清启动守卫，避免误清后不再提示
        case "$_arc" in
            0|5) [ "$_lrc" = "0" ] && susfs_kernel_ready && clear_boot_guard ;;
        esac
        if [ "$_lrc" != "0" ] || [ "$_arc" != "0" ]; then ( report_failure "manual_failed" >> "$STATE/stats.log" 2>&1 & ) 2>/dev/null || true; fi
        exit "$_arc"
        ;;
    apply)
        sh "$MODDIR/apply.sh"
        _arc=$?
        case "$_arc" in
            0|5) susfs_kernel_ready && clear_boot_guard ;;
        esac
        if [ "$_arc" != "0" ]; then ( report_failure "apply_failed" >> "$STATE/stats.log" 2>&1 & ) 2>/dev/null || true; fi
        exit "$_arc"
        ;;
    pid_guard_bundle)
        # PID 隐藏页一次性取回：配置（b64 一行）+ 7 个状态字段。
        # 不走完整 status：那里要算 kallsyms / 规则数 / 管理器探测，对这一个页面没必要。
        printf 'conf:'
        [ -f "$CONFIG/pid_guard.conf" ] && base64 < "$CONFIG/pid_guard.conf" 2>/dev/null | tr -d '\n'
        printf '\n'
        pg_status_fields
        ;;

    pid_guard_reload)
        # 只重载可选的 PID 隐藏组件：不碰 SUSFS 规则、不触发 LKM 加载。
        # KMI 必须优先尊重合法 force_kmi，再用 select_kmi 现算（$KMI 只在 status() 内部赋值，
        # 这里为空会掉进 pid_guard.sh 的 uname -r 兜底，而 osrelease 可能已被本模块伪装）
        _pg_kmi=""
        _pg_fk=$(cfg_get force_kmi "" 2>/dev/null)
        case "$_pg_fk" in *[!A-Za-z0-9._-]*) _pg_fk="" ;; esac
        if [ -n "$_pg_fk" ] && [ -s "$MODDIR/lib/pid_guard/$_pg_fk/generic_pid_guard.ko" ]; then
            _pg_kmi="$_pg_fk"
        fi
        if [ -z "$_pg_kmi" ] && [ -f "$MODDIR/kmi.sh" ]; then
            . "$MODDIR/kmi.sh"
            _pg_rel=$(real_kernel_release 2>/dev/null)
            _pg_kmi=$(select_kmi "$_pg_rel" "$MODDIR" 2>/dev/null) || _pg_kmi=""
        fi
        [ -n "$_pg_kmi" ] || _pg_kmi=$(cat "$STATE/.kmi" 2>/dev/null)
        PG_MANUAL=1 sh "$MODDIR/pid_guard.sh" "${_pg_kmi:-unknown}"
        _prc=$?
        if [ "$_prc" = "0" ] && [ -d /sys/module/generic_pid_guard ]; then
            # 存活观察 2 秒后再清除守卫标记：若挂钩后立即触发 panic，下次开机将自动暂停 pid_guard
            sleep 2
            rm -f "$STATE/pid_guard.loading" 2>/dev/null
        fi
        echo "pid_guard_result=$(grep -m1 '^result=' "$STATE/pid_guard.status" 2>/dev/null | cut -d= -f2)"
        exit "$_prc"
        ;;
    allow_lkm)
        _cf_gate || { echo "文件与发布包不一致，拒绝执行"; exit 1; }
        mkdir -p "$CONFIG" 2>/dev/null
        date '+%F %T' > "$CONFIG/allow_lkm_on_kernelpatch" 2>/dev/null
        rm -f "$STATE/config_backup/allow_lkm_on_kernelpatch" 2>/dev/null
        if [ -f "$CONFIG/allow_lkm_on_kernelpatch" ]; then
            echo "allowed"
        else
            echo "failed"
            exit 1
        fi
        ;;
    disallow_lkm)
        _cf_gate || { echo "文件与发布包不一致，拒绝执行"; exit 1; }
        rm -f "$CONFIG/allow_lkm_on_kernelpatch" 2>/dev/null
        rm -f "$STATE/config_backup/allow_lkm_on_kernelpatch" 2>/dev/null
        echo "disallowed"
        ;;
    crash_ack)
        if pstore_crash_ack; then echo "acked"; else echo "failed"; exit 1; fi
        ;;
    crash_dmesg)
        # pstore 为空时的替代证据（1.3.3）：开机/apply 时抓到的 dmesg 告警上下文
        _cd_f="$STATE/crash_dmesg.txt"
        if [ -s "$_cd_f" ]; then
            echo "captured=$(sed -n 's/^# captured //p' "$_cd_f" 2>/dev/null | head -n1)"
            tail -n 40 "$_cd_f"
        else
            echo "无 dmesg 告警记录（pstore 也可能为空）"
        fi
        ;;
    crash_report)
        if pstore_crash_suspect; then echo "crash_suspect=yes"; else echo "crash_suspect=no"; fi
        _PCR=$(_pstore_dir)
        ls -l "$_PCR" 2>/dev/null | head -6
        [ -f "$STATE/crash_ack" ] && echo "acked=1"
        ;;
    backend_probe)
        _rel=$(real_kernel_release 2>/dev/null)
        [ -n "$_rel" ] || _rel=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
        echo "kernel=$_rel"
        if [ -f "$MODDIR/kmi.sh" ]; then
            . "$MODDIR/kmi.sh"
            echo "kmi=$(select_kmi "$_rel" "$MODDIR" 2>/dev/null)"
        fi
        echo "root_manager=$(ksu_branch 2>/dev/null)"
        echo "config_modules=$(kernel_config_get CONFIG_MODULES)"
        echo "config_kallsyms_all=$(kernel_config_get CONFIG_KALLSYMS_ALL)"
        echo "config_ksu=$(kernel_config_get CONFIG_KSU)"
        echo "config_ksu_susfs=$(kernel_config_get CONFIG_KSU_SUSFS)"
        echo "config_sus_path=$(kernel_config_get CONFIG_KSU_SUSFS_SUS_PATH)"
        echo "config_sus_mount=$(kernel_config_get CONFIG_KSU_SUSFS_SUS_MOUNT)"
        echo "config_sus_kstat=$(kernel_config_get CONFIG_KSU_SUSFS_SUS_KSTAT)"
        echo "config_open_redirect=$(kernel_config_get CONFIG_KSU_SUSFS_OPEN_REDIRECT)"
        echo "config_sus_map=$(kernel_config_get CONFIG_KSU_SUSFS_SUS_MAP)"
        if kernelpatch_present; then echo "apatch_userland=1"; else echo "apatch_userland=0"; fi
        echo "kernelpatch_kernel=$(kernelpatch_kernel_state)"
        echo "kernelpatch_version=$(kernelpatch_kernel_version)"
        _susfs_detect
        echo "susfs_kind=$_SUSFS_KIND"
        echo "proc_nodes=$(ls /proc/susfs_* 2>/dev/null | tr '\n' ' ')"
        _bp_bin=$(select_susfs_bin 2>/dev/null)
        echo "tool=${_bp_bin:-none}"
        if [ -n "$_bp_bin" ]; then
            echo "tool_version=$("$_bp_bin" show version 2>/dev/null)"
            echo "tool_variant=$("$_bp_bin" show variant 2>/dev/null)"
            echo "features:"
            "$_bp_bin" show enabled_features 2>/dev/null | sed 's/^/  /'
        fi
        echo "root_userland=$(ksu_branch 2>/dev/null)"
        echo "kernelpatch_runtime=$(kernelpatch_kernel_state)"
        echo "backend_kind=$_SUSFS_KIND"
        if [ "$_SUSFS_KIND" = "builtin" ]; then echo "backend_interface_detected=1"; else echo "backend_interface_detected=0"; fi
        _bp_bl=$(cat /sys/module/susfs_guard_lkm/parameters/kernel_bl_hide_status 2>/dev/null)
        _bp_pp=$(cat /sys/module/susfs_guard_lkm/parameters/prop_spoof_status 2>/dev/null)
        _bp_pg_hidden=0
        if [ -d /sys/module/generic_pid_guard ] && hide_list_has generic_pid_guard; then _bp_pg_hidden=1; fi
        echo "abi_match=$(abi_match_state "$_SUSFS_KIND" "$([ "$_SUSFS_KIND" = lkm ] && echo 1 || echo 0)")"
        echo "effect_verified=$(effect_verified_state "$_SUSFS_KIND" "$_bp_pg_hidden" "$_bp_bl" "$_bp_pp")"
        _bp_ar=$(cat "$STATE/apply_result" 2>/dev/null)
        echo "apply_result=${_bp_ar:-not_tested}"
        echo "ksyms_ksu=$(awk '$3 ~ /^__?ksu_/ {c++} END{print c+0}' /proc/kallsyms 2>/dev/null)"
        echo "ksyms_susfs=$(awk '$3 ~ /^susfs_/ {c++} END{print c+0}' /proc/kallsyms 2>/dev/null)"
        if pstore_crash_suspect; then
            echo "crash_evidence=observed"
        elif _cr_fc2=$(pstore_crash_foreign) && [ -n "$_cr_fc2" ]; then
            echo "crash_evidence=foreign:$_cr_fc2"
        elif pstore_crash_unknown; then
            echo "crash_evidence=unknown"
        elif [ -d /sys/fs/pstore ]; then
            echo "crash_evidence=not_observed"
        else
            echo "crash_evidence=unavailable"
        fi
        ;;
    export_log)
        umask 077
        _outdir=/sdcard/Download
        [ -d "$_outdir" ] || _outdir=/data/local/tmp
        _out=$(mktemp "$_outdir/susfs_allinone-log-XXXXXX.txt" 2>/dev/null)
        [ -n "$_out" ] || _out="$_outdir/susfs_allinone-log-$$.txt"
        {
            echo "LKM SUSFS管理器 日志导出"
            echo "WARNING: 文件含隐藏路径、模块挂载点和 install_id；分享前请检查，用完建议删除。"
            echo "time=$(date '+%F %T' 2>/dev/null)"
            echo "module=$(get_prop version) / versionCode=$(get_prop versionCode)"
            echo "osrelease=$(cat /proc/sys/kernel/osrelease 2>/dev/null)"
            echo "manager=$(ksu_branch 2>/dev/null)"
            echo "===== status ====="
            sh "$MODDIR/ctl.sh" status 2>&1
            echo "===== load.log (tail 200) ====="
            log_read_clean "$MODDIR/load.log" 200
            _el_ll=$(log_read_clean "$MODDIR/load.log" | wc -l | tr -d ' ')
            case "$_el_ll" in ''|*[!0-9]*) _el_ll=0 ;; esac
            if [ "$_el_ll" -le 2 ] && [ -s "$MODDIR/load.log.1" ]; then
                echo "===== load.log.1 (tail 100) ====="
                log_read_clean "$MODDIR/load.log.1" 100
            fi
            echo "===== apply.log (tail 300) ====="
            log_read_clean "$MODDIR/apply.log" 300
            _el_al=$(log_read_clean "$MODDIR/apply.log" | wc -l | tr -d ' ')
            case "$_el_al" in ''|*[!0-9]*) _el_al=0 ;; esac
            if [ "$_el_al" -le 2 ] && [ -s "$MODDIR/apply.log.1" ]; then
                echo "===== apply.log.1 (tail 100) ====="
                log_read_clean "$MODDIR/apply.log.1" 100
            fi
            echo "===== pstore (crash summary) ====="
            _el_pdir=$(_pstore_dir)
            _el_pout=""
            if [ -d "$_el_pdir" ]; then
                _el_pout=$(
                    for _el_pf in "$_el_pdir"/*; do
                        [ -r "$_el_pf" ] || continue
                        _el_ctx=$(pstore_fault_context "$_el_pf")
                        [ -n "$_el_ctx" ] || continue
                        echo "--- ${_el_pf##*/} ---"
                        printf '%s\n' "$_el_ctx"
                    done | head -n 120
                )
            fi
            if [ -n "$_el_pout" ]; then
                printf '%s\n' "$_el_pout"
            else
                echo "none"
            fi
            echo "===== crash_dmesg.txt (tail 80) ====="
            if [ -s "$STATE/crash_dmesg.txt" ]; then
                log_read_clean "$STATE/crash_dmesg.txt" 80
            else
                echo "none"
            fi
            echo "===== stats.log (tail 50) ====="
            if [ -s "$STATE/stats.log" ]; then
                log_read_clean "$STATE/stats.log" 50
            else
                echo "none"
            fi
        } > "$_out" 2>/dev/null
        if [ -s "$_out" ]; then
            chmod 600 "$_out" 2>/dev/null
            echo "$_out"
        else
            echo "export failed"
            exit 1
        fi
        ;;
    log)
        _lg_sec=${2:-all}
        case "$_lg_sec" in
            load)
                echo "===== load.log ====="
                log_read_clean "$MODDIR/load.log" 120
                ;;
            apply)
                echo "===== apply.log ====="
                log_read_clean "$MODDIR/apply.log" 180
                ;;
            crash)
                echo "===== crash ====="
                _lg_pdir=$(_pstore_dir)
                _lg_pout=""
                if [ -d "$_lg_pdir" ]; then
                    _lg_pout=$(
                        for _lg_pf in "$_lg_pdir"/*; do
                            [ -r "$_lg_pf" ] || continue
                            _lg_ctx=$(pstore_fault_context "$_lg_pf")
                            [ -n "$_lg_ctx" ] || continue
                            echo "--- ${_lg_pf##*/} ---"
                            printf '%s\n' "$_lg_ctx"
                        done | head -n 80
                    )
                fi
                if [ -n "$_lg_pout" ]; then
                    printf '%s\n' "$_lg_pout"
                fi
                if [ -s "$STATE/crash_dmesg.txt" ]; then
                    echo "--- crash_dmesg.txt ---"
                    log_read_clean "$STATE/crash_dmesg.txt" 40
                fi
                [ -z "$_lg_pout" ] && [ ! -s "$STATE/crash_dmesg.txt" ] && echo "无崩溃记录"
                ;;
            stats)
                echo "===== stats.log ====="
                if [ -s "$STATE/stats.log" ]; then
                    log_read_clean "$STATE/stats.log" 40
                else
                    echo "无统计记录"
                fi
                ;;
            all|*)
                echo "===== load.log ====="
                log_read_clean "$MODDIR/load.log" 120
                echo "===== apply.log ====="
                log_read_clean "$MODDIR/apply.log" 180
                echo "===== crash ====="
                _lg_pdir=$(_pstore_dir)
                _lg_pout=""
                if [ -d "$_lg_pdir" ]; then
                    _lg_pout=$(
                        for _lg_pf in "$_lg_pdir"/*; do
                            [ -r "$_lg_pf" ] || continue
                            _lg_ctx=$(pstore_fault_context "$_lg_pf")
                            [ -n "$_lg_ctx" ] || continue
                            echo "--- ${_lg_pf##*/} ---"
                            printf '%s\n' "$_lg_ctx"
                        done | head -n 80
                    )
                fi
                if [ -n "$_lg_pout" ]; then
                    printf '%s\n' "$_lg_pout"
                fi
                if [ -s "$STATE/crash_dmesg.txt" ]; then
                    echo "--- crash_dmesg.txt ---"
                    log_read_clean "$STATE/crash_dmesg.txt" 40
                fi
                [ -z "$_lg_pout" ] && [ ! -s "$STATE/crash_dmesg.txt" ] && echo "无崩溃记录"
                echo "===== stats.log ====="
                if [ -s "$STATE/stats.log" ]; then
                    log_read_clean "$STATE/stats.log" 40
                else
                    echo "无统计记录"
                fi
                ;;
        esac
        ;;
    clear_log)
        # WebUI 日志页的「清理」：把当前日志轮转成 .1（保留最后一轮便于回看），
        # 新日志从一行分隔头开始，避免直接清空后排查时什么线索都没有。
        _cl_n=0
        for _cl_f in load.log apply.log; do
            _cl_p="$MODDIR/$_cl_f"
            [ -f "$_cl_p" ] || continue
            _cl_sz=$(wc -c < "$_cl_p" 2>/dev/null)
            case "$_cl_sz" in ''|*[!0-9]*) _cl_sz=0 ;; esac
            [ "$_cl_sz" -gt 0 ] || continue
            mv -f "$_cl_p" "$_cl_p.1" 2>/dev/null || : > "$_cl_p" 2>/dev/null
            printf '=== %s 已被清理 %s（上一份保留为 %s.1）===\n' "$_cl_f" "$(now_stamp)" "$_cl_f" >> "$_cl_p" 2>/dev/null
            _cl_n=$((_cl_n + 1))
        done
        if [ -s "$STATE/stats.log" ]; then
            mv -f "$STATE/stats.log" "$STATE/stats.log.1" 2>/dev/null || : > "$STATE/stats.log" 2>/dev/null
        fi
        printf 'cleared=%s\n' "$_cl_n"
        ;;
    clear_logs)
        # 连 .1 备份一起删（用户明确要"全清"时用）
        _cls_n=0
        for _cls_f in "$MODDIR/load.log" "$MODDIR/apply.log" "$MODDIR/load.log.1" "$MODDIR/apply.log.1"; do
            [ -f "$_cls_f" ] || continue
            rm -f "$_cls_f" 2>/dev/null && _cls_n=$((_cls_n + 1))
        done
        rm -f "$STATE/stats.log" "$STATE/stats.log.1" 2>/dev/null
        printf 'removed=%s\n' "$_cls_n"
        ;;
    get_config)
        lock_acquire "$STATE/apply.lock" 180 200 || exit 1
        trap 'lock_release "$STATE/apply.lock"' EXIT
        cfg_purge_reserved locked || exit 1
        # 全新安装（只有 config.ini.default）时以前会 rc=1 且 stdout 为空，
        # 调用方拿不到任何配置也没法判断是「没装好」还是「读失败」。
        # 与其它子命令一致：先 ensure 出 config.ini，再读。
        cfg_ensure 2>/dev/null
        [ -f "$CONFIG/config.ini" ] || { echo "missing config"; exit 1; }
        cat "$CONFIG/config.ini"
        ;;
    get_bundle)
        lock_acquire "$STATE/apply.lock" 180 200 || exit 1
        trap 'lock_release "$STATE/apply.lock"' EXIT
        cfg_purge_reserved locked || exit 1
        # 一次调用取回 config.ini + 7 个规则文件：WebUI 配置页原来要 8 次往返，
        # 每次都要经过 WebView 桥接 + 起一个 shell，加起来一两秒。
        # 输出：每行 name:b64（base64 去掉换行），顺序固定，缺文件给空串。
        # 全部读取/编码成功后再输出；分开检查编码器与过滤器，避免管道吞错。
        _gb_dir=$(mktemp -d "$STATE/.get_bundle.XXXXXX") || exit 1
        trap 'rm -rf "$_gb_dir"; lock_release "$STATE/apply.lock"' EXIT
        trap 'exit 1' HUP INT TERM
        _gb_emit() {
            printf '%s:' "$1" || return 1
            if [ -f "$CONFIG/$2" ]; then
                base64 < "$CONFIG/$2" > "$_gb_dir/encoded" || return 1
                tr -d '\n' < "$_gb_dir/encoded" || return 1
            fi
            printf '\n'
        }
        if ! {
            _gb_emit config config.ini &&
            _gb_emit sus_path sus_path.txt &&
            _gb_emit sus_path_loop sus_path_loop.txt &&
            _gb_emit hide_modules hide_modules.txt &&
            _gb_emit skip_hide skip_hide.txt &&
            _gb_emit sus_mount sus_mount.txt &&
            _gb_emit try_umount try_umount.txt &&
            _gb_emit sus_map sus_map.txt
        } > "$_gb_dir/bundle"; then
            echo "bundle read failed" >&2
            exit 1
        fi
        _gb_output=$(cat "$_gb_dir/bundle") || exit 1
        printf '%s\n' "$_gb_output"
        ;;
    prop_spoof_bundle)
        # 状态页一次取回：请求值、内核是否提供、已改写记录数、目标值文件是否就位
        prop_targets_seed >/dev/null 2>&1 || true
        _pb_want=$(cfg_get prop_spoof 0)
        case "$_pb_want" in 0|1) ;; *) _pb_want=0 ;; esac
        _pb_param=/sys/module/susfs_guard_lkm/parameters/prop_spoof_status
        if [ -e "$_pb_param" ]; then
            _pb_rec=$(sed -n 's/^records=//p' "$_pb_param" 2>/dev/null)
            _pb_sup=1
        else
            _pb_rec=""; _pb_sup=0
        fi
        case "$_pb_rec" in ''|*[!0-9]*) _pb_rec=0 ;; esac
        [ -f "$CONFIG/prop_spoof.conf" ] && _pb_t=1 || _pb_t=0
        printf 'requested=%s\n' "$_pb_want"
        printf 'supported=%s\n' "$_pb_sup"
        printf 'records=%s\n' "$_pb_rec"
        printf 'targets_present=%s\n' "$_pb_t"
        ;;
    prop_targets_get)
        prop_targets_seed >/dev/null 2>&1 || true
        cat "$CONFIG/prop_spoof.conf" 2>/dev/null
        ;;
    prop_targets_set)
        # 用法：prop_targets_set <base64>（WebUI 用）；无参数时从 stdin 读（手工用）。
        # 只接受已知键与 "KEY = VALUE"，值限定为紧凑 token —— 这里写进去的内容会
        # 直接决定属性被改成什么，不允许出现空白、分号或引号。
        lock_acquire "$STATE/apply.lock" 180 200 || { echo "busy"; exit 1; }
        trap 'lock_release "$STATE/apply.lock"' EXIT
        prop_targets_seed >/dev/null 2>&1 || true
        _pt_in="$CONFIG/.prop_spoof.in.$$"
        _pt_out="$CONFIG/.prop_spoof.out.$$"
        if [ "$#" -ge 2 ]; then
            if [ -z "${2:-}" ]; then
                : > "$_pt_in"
            else
                valid_b64 "$2" || { echo "invalid base64"; exit 1; }
                printf '%s' "$2" | base64 -d > "$_pt_in" 2>/dev/null || { rm -f "$_pt_in"; echo "decode failed"; exit 1; }
            fi
        else
            cat > "$_pt_in"
        fi
        _pt_bad=""
        : > "$_pt_out" || { rm -f "$_pt_in"; exit 1; }
        while IFS= read -r _pt_l || [ -n "$_pt_l" ]; do
            _pt_l=${_pt_l%"$_CFG_CR"}
            case "$_pt_l" in
                ''|'#'*) printf '%s\n' "$_pt_l" >> "$_pt_out"; continue ;;
            esac
            case "$_pt_l" in
                *=*) ;;
                *) _pt_bad="行格式不是 KEY = VALUE: $_pt_l"; break ;;
            esac
            _pt_k=$(printf '%s' "${_pt_l%%=*}" | tr -d '[:space:]')
            _pt_v=$(printf '%s' "${_pt_l#*=}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
            case "$_pt_k" in
                verifiedbootstate|flash.locked|vbmeta.device_state|device_state|partition_verified|vbmeta.digest|security_patch|vendor_patch|boot_patch|manufacturer) ;;
                *) _pt_bad="未知键: $_pt_k"; break ;;
            esac
            case "$_pt_v" in
                '') _pt_bad="键 $_pt_k 的值为空"; break ;;
                *[!A-Za-z0-9._:+-]*) _pt_bad="键 $_pt_k 的值含非法字符"; break ;;
            esac
            printf '%s = %s\n' "$_pt_k" "$_pt_v" >> "$_pt_out"
        done < "$_pt_in"
        rm -f "$_pt_in"
        if [ -n "$_pt_bad" ]; then
            rm -f "$_pt_out"
            echo "invalid: $_pt_bad"
            exit 1
        fi
        if ! mv -f "$_pt_out" "$CONFIG/prop_spoof.conf"; then
            rm -f "$_pt_out"
            echo "failed: write"
            exit 1
        fi
        if [ "$(cfg_get prop_spoof 0)" = "1" ]; then
            printf '1\n' > /sys/module/susfs_guard_lkm/parameters/prop_spoof 2>/dev/null || true
            _pt_rec=$(sed -n 's/^records=//p' /sys/module/susfs_guard_lkm/parameters/prop_spoof_status 2>/dev/null)
            printf 'ok records=%s\n' "${_pt_rec:-0}"
        else
            printf 'ok records=0\n'
        fi
        ;;
    get_file)
        case "$2" in
            sus_path|sus_path_loop|sus_mount|try_umount|hide_modules|skip_hide|sus_map)
                cat "$CONFIG/$2.txt" 2>/dev/null
                ;;
            *)
                echo "unknown file"
                exit 1
                ;;
        esac
        ;;
    save_apply)
        # 一次性「保存 + 应用 + 摘要」：WebUI 的「保存并应用」原来要 3 次往返
        # （set_bundle → apply → status），每次 ksu.exec 都有固定开销，实测把 3 秒的操作
        # 拖成半分钟。这里在模块侧串起来，WebUI 只发一次调用。
        _sa_out=$(sh "$0" set_bundle "${2:-}" 2>&1)
        _sa_rc=$?
        printf '%s\n' "$_sa_out"
        if [ "$_sa_rc" != "0" ] || ! printf '%s' "$_sa_out" | grep -q '^saved$'; then
            exit "$_sa_rc"
        fi
        # apply.sh 自己把 stdout 重定向进 apply.log，所以摘要要从日志尾部取
        sh "$MODDIR/apply.sh" >/dev/null 2>&1
        _sa_arc=$?
        log_read_clean "$MODDIR/apply.log" 2
        _sa_rules=$(awk '/^path=/ && !/\[ours:/ {p=$1; sub(/^path=/,"",p); if (!seen[p]++) n++} END {print n+0}' /proc/susfs_path 2>/dev/null)
        case "$_sa_rules" in ''|*[!0-9]*) _sa_rules=0 ;; esac
        _sa_res=$(cat "$STATE/apply_result" 2>/dev/null)
        _sa_fails=$(cat "$STATE/apply_fails" 2>/dev/null)
        case "$_sa_fails" in ''|*[!0-9]*) _sa_fails=0 ;; esac
        _sa_bl=$(cat /sys/module/susfs_guard_lkm/parameters/kernel_bl_hide_status 2>/dev/null || echo unsupported)
        _sa_pp=$(cat /sys/module/susfs_guard_lkm/parameters/prop_spoof_status 2>/dev/null || echo unsupported)
        _sa_pv=$(cat "${PV_PARAM_DIR:-/sys/module/susfs_guard_lkm/parameters}/proc_view_status" 2>/dev/null | sed -n 's/.*enabled=\([0-9]*\).*/\1/p')
        case "$_sa_arc" in
            0|5) susfs_kernel_ready && clear_boot_guard ;;
        esac
        if [ "$_sa_arc" != "0" ] && [ "$_sa_arc" != "5" ]; then
            ( report_failure "apply_failed" >> "$STATE/stats.log" 2>&1 & ) 2>/dev/null || true
        fi
        printf 'rules=%s\napply_fails=%s\napply_result=%s\napply_code=%s\nkernel_bl_hide_status=%s\nprop_spoof_status=%s\nproc_view_runtime=%s\n' \
            "$_sa_rules" "$_sa_fails" "${_sa_res:-unknown}" "$_sa_arc" "$_sa_bl" "$_sa_pp" "$_sa_pv"
        exit "$_sa_arc"
        ;;
    set_config)
        lock_acquire "$STATE/apply.lock" 180 200 || exit 1
        trap 'lock_release "$STATE/apply.lock"' EXIT
        [ -n "$2" ] || { echo "empty config"; exit 1; }
        valid_b64 "$2" || { echo "invalid base64"; exit 1; }
        printf '%s' "$2" | base64 -d > "$CONFIG/config.ini.tmp" || { echo "decode failed"; exit 1; }
        if ! _err=$(validate_config_file "$CONFIG/config.ini.tmp"); then
            rm -f "$CONFIG/config.ini.tmp"
            echo "rejected: $_err"
            exit 1
        fi
        # 写配置与 apply 互斥：否则 apply 可能读到半截文件（mv 是原子的，但两处同时改会互相覆盖）
        _sc_mark_ok=1
        if cfg_preserve_stats "$CONFIG/config.ini.tmp"; then
            # mv 失败必须报错：以前无条件往下走，配置没换新却回 "saved"
            if ! mv -f "$CONFIG/config.ini.tmp" "$CONFIG/config.ini"; then
                rm -f "$CONFIG/config.ini.tmp" 2>/dev/null
                echo "write failed"
                exit 1
            fi
            _sc_rc=0
            # auto_load=0 要同步 disable_autoload，否则下次开机仍会自动加载。
            # 标记同步失败同样不能报成功：否则界面显示已保存，重启后开关却按旧值生效。
            _sc_auto=""
            while IFS= read -r _sc_l || [ -n "$_sc_l" ]; do
                case "$_sc_l" in auto_load=*) _sc_auto=${_sc_l#*=} ;; esac
            done < "$CONFIG/config.ini" 2>/dev/null
            case "$_sc_auto" in
                0) touch "$MODDIR/disable_autoload" 2>/dev/null || _sc_mark_ok=0 ;;
                1) rm -f "$MODDIR/disable_autoload" 2>/dev/null || _sc_mark_ok=0 ;;
            esac
        else
            _sc_rc=1
        fi
        [ "$_sc_rc" = "0" ] || { echo "busy"; exit 1; }
        [ "$_sc_mark_ok" = "1" ] || { echo "config saved but autoload marker sync failed"; exit 1; }
        echo "saved"
        ;;
    set_file)
        case "$2" in
            sus_path|sus_path_loop|sus_mount|try_umount|hide_modules|skip_hide|sus_map)
                ;;
            *)
                echo "unknown file"
                exit 1
                ;;
        esac
        b64="$3"
        if [ -n "$b64" ] && ! valid_b64 "$b64"; then
            echo "invalid base64"
            exit 1
        fi
        if [ -n "$b64" ]; then
            printf '%s' "$b64" | base64 -d > "$CONFIG/$2.txt.tmp" || { rm -f "$CONFIG/$2.txt.tmp"; echo "decode failed"; exit 1; }
        else
            : > "$CONFIG/$2.txt.tmp" || { rm -f "$CONFIG/$2.txt.tmp"; echo "write failed"; exit 1; }
        fi
        if ! mv -f "$CONFIG/$2.txt.tmp" "$CONFIG/$2.txt"; then
            rm -f "$CONFIG/$2.txt.tmp" 2>/dev/null
            echo "write failed"
            exit 1
        fi
        echo "saved"
        ;;
    set_bundle)
        # 和 apply 共用一把锁，避免写规则文件时被另一次 apply 读到半截
        lock_acquire "$STATE/apply.lock" 300 400 || { echo "apply busy"; exit 1; }
        trap 'lock_release "$STATE/apply.lock"' EXIT
        # 一次写入 config + 7 个规则文件（WebUI 保存从 8 次调用降到 1 次）。
        #
        # 线格式：外层 base64( 内层 ) ，内层为 8 段用 | 连接：
        #   段格式 v2（当前）：<解码后字节数>:<base64>
        #   段格式 v1（1.2.8 及更早）：<base64>
        # 带长度是为了能识别「base64 4 字符边界截断」——截断后仍是合法 base64，
        # 解出来只是内容前缀，重编码校验也一致，只有长度比对能发现。
        [ -n "$2" ] || { echo "empty bundle"; exit 1; }
        valid_b64 "$2" || { echo "invalid base64"; exit 1; }
        _raw=$(printf '%s' "$2" | base64 -d 2>/dev/null) || { echo "decode failed"; exit 1; }
        # 纯 shell 切分 8 段：省去 tr|wc + 8 次 cut 子进程；必须恰好 8 段（7 个 '|'）
        _rest="$_raw"
        _nsep=0
        while :; do
            case "$_rest" in
                *'|'*) _nsep=$((_nsep + 1)); _rest=${_rest#*'|'} ;;
                *) break ;;
            esac
        done
        if [ "$_nsep" != "7" ]; then
            echo "rejected: expect 8 segments, got $((_nsep + 1))"
            exit 1
        fi
        _dir="$CONFIG/.bundle.$$"
        rm -rf "$_dir"
        mkdir -p "$_dir" || { echo "tmp dir failed"; exit 1; }
        _names="config.ini sus_path.txt sus_path_loop.txt hide_modules.txt skip_hide.txt sus_mount.txt try_umount.txt sus_map.txt"
        _bad=""
        _rest="$_raw|"
        for _n in $_names; do
            _seg=${_rest%%'|'*}
            _rest=${_rest#*'|'}
            # 段内长度前缀（v2）；没有前缀就按 v1 处理，兼容 1.2.8 客户端
            _expect=""
            case "$_seg" in
                *:*)
                    _head=${_seg%%:*}
                    case "$_head" in
                        ''|*[!0-9]*) ;;                       # 不是长度前缀，按 v1 处理
                        *) _expect=$_head; _seg=${_seg#*:} ;;
                    esac
                    ;;
            esac
            if [ -z "$_seg" ]; then
                : > "$_dir/$_n" 2>/dev/null || { _bad="decode $_n"; break; }
                _got=0
            else
                if ! printf '%s' "$_seg" | base64 -d > "$_dir/$_n" 2>/dev/null; then
                    _bad="decode $_n"
                    break
                fi
                # toybox 的 base64 -d 对非法输入也返回 0：非空段解出 0 字节必然有问题
                if [ ! -s "$_dir/$_n" ]; then
                    _bad="decode $_n (空输出)"
                    break
                fi
                _got=""
            fi
            if [ -n "$_expect" ]; then
                if [ -z "$_got" ]; then
                    _got=$(wc -c < "$_dir/$_n")
                    _got=${_got#"${_got%%[![:space:]]*}"}
                    _got=${_got%"${_got##*[![:space:]]}"}
                fi
                if [ "$_got" != "$_expect" ]; then
                    _bad="decode $_n (长度不符：期望 $_expect，实际 $_got)"
                    break
                fi
            elif [ -n "$_seg" ]; then
                # v1 无法做长度校验，退化为重编码比对（能拦住非法/半截编码）
                _reenc=$(base64 < "$_dir/$_n" 2>/dev/null | tr -d '\n')
                _orig=$(printf '%s' "$_seg" | tr -d '\n')
                if [ "$_reenc" != "$_orig" ]; then
                    _bad="decode $_n (内容不完整)"
                    break
                fi
            fi
        done
        if [ -z "$_bad" ] && [ ! -s "$_dir/config.ini" ]; then
            # 0 字节 config.ini 不可能是有意保存的结果，直接拒绝（旧的 validate 会放行空文件）
            _bad="config.ini 为空"
        fi
        if [ -z "$_bad" ]; then
            _err=$(validate_config_file "$_dir/config.ini") || _bad="config: $_err"
        fi
        if [ -n "$_bad" ]; then
            rm -rf "$_dir"
            echo "rejected: $_bad"
            exit 1
        fi
        cfg_preserve_stats "$_dir/config.ini" || { echo "stats merge failed"; exit 1; }
        _old="$CONFIG/.bundle.old.$$"
        rm -rf "$_old"; mkdir -p "$_old" 2>/dev/null || { rm -rf "$_dir"; echo "tmp dir failed"; exit 1; }
        _existed=""
        set --
        for _n in $_names; do
            if [ -e "$CONFIG/$_n" ]; then
                if [ ! -f "$CONFIG/$_n" ]; then
                    echo "backup failed: $_n; recovery: $_old"; rm -rf "$_dir"; exit 1
                fi
                set -- "$@" "$CONFIG/$_n"
                _existed="$_existed $_n"
            fi
        done
        if [ "$#" -gt 0 ]; then
            if ! cp -p "$@" "$_old/" 2>/dev/null; then
                echo "backup failed: copy; recovery: $_old"; rm -rf "$_dir"; exit 1
            fi
            for _n in $_existed; do
                [ -f "$_old/$_n" ] || { echo "backup failed: $_n; recovery: $_old"; rm -rf "$_dir"; exit 1; }
            done
        fi
        _moved=""
        for _n in $_names; do
            if mv -f "$_dir/$_n" "$CONFIG/$_n" 2>/dev/null; then
                _moved="$_moved $_n"
            else
                for _r in $_moved; do
                    case " $_existed " in
                        *" $_r "*)
                            cp -p "$_old/$_r" "$CONFIG/$_r.restore.$$" 2>/dev/null &&
                                mv -f "$CONFIG/$_r.restore.$$" "$CONFIG/$_r" || echo "restore failed: $_r; recovery: $_old"
                            ;;
                        *)
                            # 失败前新建的文件没有旧备份，回滚时要删除，不能留下半套配置
                            rm -f "$CONFIG/$_r" 2>/dev/null
                            ;;
                    esac
                done
                rm -rf "$_dir"
                echo "write failed: $_n; recovery: $_old"
                exit 1
            fi
        done
        rm -rf "$_dir" "$_old"
        # 同步自动加载标记（load.sh 会检查 disable_autoload）
        _al=""
        while IFS='=' read -r _ak _av; do
            _av=${_av%"$_CFG_CR"}
            [ "$_ak" = "auto_load" ] && _al=$_av
        done < "$CONFIG/config.ini" 2>/dev/null
        case "$_al" in
            0) touch "$MODDIR/disable_autoload" 2>/dev/null ;;
            1) rm -f "$MODDIR/disable_autoload" 2>/dev/null ;;
        esac
        echo "saved"
        ;;
    switches_apply)
        # 只应用内核侧开关：统一走 common.sh 的 apply_* 函数，避免这里再写一套手写参数
        # （审计 H3：两套实现曾在 save_real_uname、空目标跳过、unsupported 语义上不一致）
        _sw_rc=0; _sw_msg=""
        # cfg_load 会把配置读成全局变量，apply_* 函数依赖它们
        cfg_load
        _sw_bh=${kernel_bl_hide:-0}; case "$_sw_bh" in 0|1) ;; *) _sw_bh=0 ;; esac
        _sw_ps=${prop_spoof:-0};     case "$_sw_ps" in 0|1) ;; *) _sw_ps=0 ;; esac
        _sw_pv=${proc_view:-0};      case "$_sw_pv" in 0|1) ;; *) _sw_pv=0 ;; esac
        _sw_pvd=${PV_PARAM_DIR:-/sys/module/susfs_guard_lkm/parameters}
        if [ "${spoof_uname:-0}" = "1" ] && [ "$_sw_pv" != "1" ] && [ -e "$_sw_pvd/proc_view" ]; then
            proc_view=1
            _sw_pv=1
        fi
        prop_targets_seed >/dev/null 2>&1 || true
        for _sw_f in apply_kernel_bl_hide apply_prop_spoof apply_proc_view; do
            _sw_out=$($_sw_f 2>&1); _sw_c=$?
            case "$_sw_c" in
                0) ;;
                2) _sw_msg="$_sw_msg ${_sw_f#apply_}=unsupported" ;;
                *) _sw_msg="$_sw_msg ${_sw_f#apply_}=failed"; _sw_rc=1 ;;
            esac
            [ -n "$_sw_out" ] && printf '%s\n' "$_sw_out"
        done
        printf 'kernel_bl_hide=%s prop_spoof=%s proc_view=%s\n' "$_sw_bh" "$_sw_ps" "$_sw_pv"
        _sw_bl=$(cat "${PV_PARAM_DIR:-/sys/module/susfs_guard_lkm/parameters}/kernel_bl_hide_status" 2>/dev/null)
        _sw_pp=$(cat "${PV_PARAM_DIR:-/sys/module/susfs_guard_lkm/parameters}/prop_spoof_status" 2>/dev/null)
        _sw_pvs=$(cat "${PV_PARAM_DIR:-/sys/module/susfs_guard_lkm/parameters}/proc_view_status" 2>/dev/null)
        [ -n "$_sw_bl" ] && printf 'bl_status=%s\n' "$_sw_bl"
        [ -n "$_sw_pp" ] && printf 'prop_status=%s\n' "$_sw_pp"
        [ -n "$_sw_pvs" ] && printf 'pv_status=%s\n' "$_sw_pvs"
        [ -n "$_sw_msg" ] && printf 'unsupported:%s\n' "$_sw_msg"
        exit $_sw_rc
        ;;
    set_stats)
        # 关于页的匿名统计开关：单独入口，切换即生效（无需再点「保存并应用」）
        case "${2:-}" in 0|1) ;; *) echo "bad value"; exit 1 ;; esac
        lock_acquire "$STATE/apply.lock" 180 200 || { echo "apply busy"; exit 1; }
        trap 'lock_release "$STATE/apply.lock"' EXIT
        mkdir -p "$CONFIG" 2>/dev/null
        cfg_ensure
        [ -f "$CONFIG/config.ini" ] || : > "$CONFIG/config.ini"
        cfg_stage_key "$CONFIG/config.ini" anonymous_stats "$2" || { echo "write failed"; exit 1; }
        lock_release "$STATE/apply.lock"
        trap - EXIT
        if [ "$2" = "0" ]; then
            # 关闭立即撤销本地 token，之后不再请求
            rm -f "$(stats_token_file)" 2>/dev/null
        else
            # setsid 脱离当前会话，避免父 shell 退出时被 SIGHUP 打断（实测会 Hangup）
            if [ -x /system/bin/setsid ]; then
                setsid sh "$MODDIR/ctl.sh" report_install >> "$STATE/stats.log" 2>&1 &
            else
                ( report_install >> "$STATE/stats.log" 2>&1 & ) 2>/dev/null || true
            fi
        fi
        echo "saved"
        ;;
    set_flag)
        # 白名单标记位，写入 state 下的独立文件（不进 config.ini，避免被通用写入器绕过）
        case "$2" in
            force_bl_unlocked) ;;
            *) echo "unknown flag"; exit 1 ;;
        esac
        case "$3" in
            0|1) ;;
            *) echo "bad value"; exit 1 ;;
        esac
        # 写入独立标记文件，而不是 config.ini：
        # 这样 set_config / set_bundle 这类通用配置写入器无法绕过前端的强制确认
        lock_acquire "$STATE/apply.lock" 180 200 || exit 1
        trap 'lock_release "$STATE/apply.lock"' EXIT
        set_force_bl "$3" || exit 1
        # 清理旧版写在 config.ini 里的同键，避免两处取值不一致
        if [ -f "$CONFIG/config.ini" ]; then
            sed -i "/^$2=/d" "$CONFIG/config.ini" 2>/dev/null
        fi
        echo "saved"
        ;;
    set_auto)
        case "$2" in
            0|1) ;;
            *) echo "bad value"; exit 1 ;;
        esac
        lock_acquire "$STATE/apply.lock" 180 200 || { echo "apply busy"; exit 1; }
        trap 'lock_release "$STATE/apply.lock"' EXIT
        mkdir -p "$CONFIG" 2>/dev/null
        cfg_ensure
        [ -f "$CONFIG/config.ini" ] || : > "$CONFIG/config.ini"
        cfg_stage_key "$CONFIG/config.ini" auto_load "$2" || { echo "write failed"; exit 1; }
        if [ "$2" = "1" ]; then
            rm -f "$MODDIR/disable_autoload"
        else
            touch "$MODDIR/disable_autoload"
        fi
        echo "saved"
        ;;
    import_legacy)
        LEGACY=/data/adb/susfs4ksu
        if [ ! -d "$LEGACY" ]; then
            echo "legacy config not found"
            exit 1
        fi
        for f in sus_path sus_mount try_umount; do
            [ -f "$LEGACY/$f.txt" ] || continue
            _tmp="$CONFIG/$f.txt.import.$$"
            if cp -f "$LEGACY/$f.txt" "$_tmp" 2>/dev/null && mv -f "$_tmp" "$CONFIG/$f.txt" 2>/dev/null; then
                :
            else
                rm -f "$_tmp"
                echo "import failed: $f"
                exit 1
            fi
        done
        # 只在为空时补默认值，避免覆盖用户自定义的隐藏模块列表
        if [ ! -s "$CONFIG/hide_modules.txt" ]; then
            printf 'kernelsu\n' > "$CONFIG/hide_modules.txt.tmp.$$" && mv -f "$CONFIG/hide_modules.txt.tmp.$$" "$CONFIG/hide_modules.txt"
        fi
        echo "imported"
        ;;

    doctor)
        doctor_scan "$CONFIG"
        ;;

    suggest_kmi)
        _sk_kmi=$(suggest_kmi "${2:-$(uname -r)}" 2>/dev/null)
        if [ -n "$_sk_kmi" ]; then
            echo "kernel=$(uname -r)"
            echo "suggest=$_sk_kmi"
            echo "how=在 config/config.ini 里设置 force_kmi=$_sk_kmi 后重新 apply"
        else
            echo "kernel=$(uname -r)"
            echo "suggest="
            echo "how=本模块未打包同版本 LKM；可试相邻 KMI，或改用内置 SUSFS 的内核"
        fi
        ;;
    reset_defaults)
        # 这是「毁灭性」操作：持 apply.lock 并先把现有 8 个文件备份到 config.bak.<时间戳>/，
        # 每步写入都检查返回值，任何一步失败就报 failed 并保留备份（audit M2）
        lock_acquire "$STATE/apply.lock" 180 200 || { echo "apply busy"; exit 1; }
        trap 'lock_release "$STATE/apply.lock"' EXIT
        _rd_stamp=$(date +%Y%m%d-%H%M%S 2>/dev/null)
        case "$_rd_stamp" in ''|*[!0-9-]*) _rd_stamp=manual ;; esac
        # 同一秒内连续 reset 不能互相覆盖（audit-legacy2 MIN-6）
        _rd_seq=0
        while [ -e "$MODDIR/config.bak.$_rd_stamp" ] && [ "$_rd_seq" -lt 100 ]; do
            _rd_seq=$((_rd_seq + 1))
            _rd_stamp=$(date +%Y%m%d-%H%M%S 2>/dev/null)
            case "$_rd_stamp" in ''|*[!0-9-]*) _rd_stamp=manual ;; esac
            [ "$_rd_seq" -gt 1 ] && _rd_stamp="$_rd_stamp-$_rd_seq"
        done
        _rd_bak="$MODDIR/config.bak.$_rd_stamp"
        _rd_ok=1
        mkdir -p "$_rd_bak" 2>/dev/null || _rd_ok=0
        if [ "$_rd_ok" = "1" ]; then
            for _rd_f in config.ini sus_path.txt sus_path_loop.txt sus_mount.txt \
                         try_umount.txt hide_modules.txt skip_hide.txt sus_map.txt; do
                [ -f "$CONFIG/$_rd_f" ] || continue
                cp -f "$CONFIG/$_rd_f" "$_rd_bak/$_rd_f" 2>/dev/null || _rd_ok=0
            done
        fi
        # 备份失败就别动原文件
        if [ "$_rd_ok" != "1" ]; then
            rm -rf "$_rd_bak" 2>/dev/null
            echo "failed: backup"
            exit 1
        fi

        _rd_write() {
            # $1=目标文件，内容走 stdin
            _rd_tmp="$1.tmp.$$"
            cat > "$_rd_tmp" 2>/dev/null || { rm -f "$_rd_tmp" 2>/dev/null; return 1; }
            mv -f "$_rd_tmp" "$1" 2>/dev/null || { rm -f "$_rd_tmp" 2>/dev/null; return 1; }
            return 0
        }

        _rd_write "$CONFIG/sus_map.txt" <<'EOF' || _rd_ok=0
# 每行一个文件路径
EOF
        _rd_write "$CONFIG/skip_hide.txt" <<'EOF' || _rd_ok=0
# 每行一个包名子串，命中则不隐藏其数据目录
duckdetector
appvisibility
nativecheck
EOF
        # 隐私开关不能因为「恢复默认」被静默打开：先记下现值，模板里替换（audit-legacy2 MAJ-6）
        _rd_stats=$(cfg_get anonymous_stats 1)
        case "$_rd_stats" in 0|1) ;; *) _rd_stats=1 ;; esac
        _rd_write "$CONFIG/config.ini" <<EOF || _rd_ok=0
# SUSFS 管理器配置
auto_load=1
hide_sus_mnts=1
anonymous_stats=$_rd_stats
avc_spoof=0
replace_rules=0
hide_ksu_loop=0
hide_revanced=0
hide_custom_rom=0
hide_compat_matrix=0
hide_gapps=0
hide_dex2oat=0
hide_scene=0
auto_try_umount=0
skip_legit_mounts=1
skip_detection_paths=1
fake_cmdline=0
fake_cmdline_value=
force_kmi=
manager_name=
hide_vendor_sepolicy=0
vold_isolation=0
watchdog_minutes=0
susfs_log=0
spoof_uname=0
spoof_uname_release=
spoof_uname_version=
coexist_force_load=0
proc_view=0
kernel_bl_hide=0
prop_spoof=0
use_fork_lkm=0
priority_uid_filter=
hidden_apps=
EOF
        _rd_write "$CONFIG/sus_path.txt" <<'EOF' || _rd_ok=0
# 每行一个要隐藏的路径，支持以 # 开头的注释
# 隐藏 /data/adb 后，SukiSU 和本模块 WebUI 仍可正常使用
/data/adb
EOF
        _rd_write "$CONFIG/hide_modules.txt" <<'EOF' || _rd_ok=0
# 每行一个模块名，写入 /proc/susfs_hide_modules
kernelsu
EOF
        _rd_write "$CONFIG/sus_path_loop.txt" <<'EOF' || _rd_ok=0
# 每行一个路径；路径可以暂时不存在，内核会在它出现后解析并隐藏
# 适合会被删除后重建的路径；静态路径请继续放 sus_path.txt
EOF
        _rd_write "$CONFIG/sus_mount.txt" <<'EOF' || _rd_ok=0
# 每行一个挂载前缀，写入 /proc/susfs_hide_mounts（前缀匹配，如 /data/adb/）
EOF
        _rd_write "$CONFIG/try_umount.txt" <<'EOF' || _rd_ok=0
# 每行一个路径，调用 ksu_susfs add_try_umount <path> 1
EOF

        if [ "$_rd_ok" != "1" ]; then
            # 有文件写失败：备份还在，提示用户从备份恢复
            echo "failed: write (备份在 $(basename "$_rd_bak"))"
            exit 1
        fi
        rm -f "$MODDIR/disable_autoload"
        # 备份只留最近 3 份，避免设备上堆一长串 config.bak.*（toybox head 不支持 -n -3，改用 awk）
        ls -1d "$MODDIR"/config.bak.* 2>/dev/null | sort | awk '{a[NR]=$0} END{for(i=1;i<=NR-3;i++) print a[i]}' | while IFS= read -r _rb; do
            rm -rf "$_rb" 2>/dev/null
        done
        echo "reset"
        echo "backup=$_rd_bak"
        ;;
    *)
        echo "unknown command: $1"
        exit 1
        ;;
esac