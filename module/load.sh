#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# 只负责按当前内核匹配并加载 SUSFS LKM，不应用规则。
# 兼容 KernelSU 官方版及 SukiSU / ReSukiSU / KernelSU Next 等分支。
MODDIR=/data/adb/modules/susfs_allinone
. "$MODDIR/common.sh"
STATE=$MODDIR/state
LOG=$MODDIR/load.log
mkdir -p "$STATE" 2>/dev/null

# 日志追加写（保留冷启动历史），超过 64KB 或含 NUL 字节时只留最近 250 行
log_trim_file "$LOG" 65536 250
exec >>"$LOG" 2>&1
_ld_t0=$(awk '{printf "%d", $1*1000}' /proc/uptime 2>/dev/null)
_ld_ver=$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null | head -1)
_ld_mode=${1:-boot}
_ld_elapsed() {
    case "$_ld_t0" in ''|*[!0-9]*) echo "?"; return ;; esac
    _ld_t1=$(awk '{printf "%d", $1*1000}' /proc/uptime 2>/dev/null)
    case "$_ld_t1" in ''|*[!0-9]*) echo "?"; return ;; esac
    _ld_ms=$((_ld_t1 - _ld_t0))
    [ "$_ld_ms" -lt 0 ] && _ld_ms=0
    awk -v m="$_ld_ms" 'BEGIN{printf "%.2fs", m/1000}'
}
echo "=== SUSFS 管理器 load $(now_stamp) [v${_ld_ver:-?} | boot=$(log_boot_tag) | ${_ld_mode}] ==="
echo "[i] root: $(root_family)"

# 加载前校验：文件被改过就不注入内核
_cf_gate || { echo "[!] 模块文件与发布包不一致，拒绝加载"; exit 1; }

# 尽早记录真实内核：此处一定还没被本模块伪装过
save_real_uname

set_description() {
    prop="$MODDIR/module.prop"
    [ -f "$prop" ] || return 0
    _tmp="$prop.tmp"
    # 用 awk 写入，避免描述里的 # & 等字符破坏 sed 表达式
    awk -v d="$1" '
        /^description=/ { print "description=" d; next }
        { print }
    ' "$prop" > "$_tmp" 2>/dev/null && mv -f "$_tmp" "$prop" 2>/dev/null
}

note_fail() {
    n=$(cat "$STATE/fail_count" 2>/dev/null)
    n=${n:-0}
    case "$n" in ''|*[!0-9]*) n=0 ;; esac
    n=$((n + 1))
    echo "$n" > "$STATE/fail_count"
}

fail() {
    echo "[!] $1"
    set_description "❌ $1"
    note_fail
    # 连续失败 3 次就暂停自动加载，避免每次开机都重试同一个确定性失败
    _fc_n=$(cat "$STATE/fail_count" 2>/dev/null)
    _fc_n=${_fc_n:-0}
    case "$_fc_n" in ''|*[!0-9]*) _fc_n=0 ;; esac
    # 先清启动守卫（保留已有的暂停标记），再按失败次数决定是否暂停。
    # 顺序反过来会被 clear_boot_guard 把刚写的 autoload_paused 清掉。
    clear_boot_guard_keep_pause
    if [ "$_fc_n" -ge 3 ]; then
        pause_autoload
        echo "[!] 已连续失败 $_fc_n 次，暂停自动加载；修复后点「加载并应用」或执行 ctl.sh resume_autoload"
        set_description "❌ $1（连续失败 $_fc_n 次，已暂停自动加载）"
    fi
    exit 1
}

[ -f "$MODDIR/disable" ] && { echo "模块已禁用"; exit 0; }
[ -f "$MODDIR/remove" ] && { echo "模块待移除"; exit 0; }
if [ -f "$MODDIR/disable_autoload" ] && [ "$1" != "manual" ]; then
    echo "自动加载已关闭"
    exit 0
fi
[ "$(getprop persist.sys.safemode)" = "1" ] && { echo "safe mode"; exit 0; }
[ "$(getprop ro.sys.safemode)" = "1" ] && { echo "safe mode"; exit 0; }

# 自动路径：已暂停则直接跳过
if [ "${1:-}" != "manual" ] && [ -f "$STATE/autoload_paused" ]; then
    echo "[i] 自动加载已暂停，跳过（ctl.sh resume_autoload 恢复）"
    exit 0
fi

# 崩溃防护 / APatch 共存防护
if pstore_crash_suspect; then
    if [ "${1:-}" != "manual" ]; then
        pause_autoload
        echo "[!] 上次启动疑似本模块崩溃（pstore 含 panic/oops 与 susfs 栈），已暂停自动加载"
        echo "[i] 确认内核稳定后执行 ctl.sh resume_autoload（会记下已确认记录）"
        set_description "❌ 上次启动疑似 SUSFS 崩溃，已暂停自动加载（ctl.sh resume_autoload）"
        exit 0
    else
        echo "[!] 警告：pstore 显示上次疑似本模块崩溃，仍按手动请求继续"
    fi
fi

# 有内核崩溃但调用栈里没有本模块（例如 vivo 的 zram 重建竞态）：只提示，不暂停自动加载
_foreign_crash=$(pstore_crash_foreign)
if [ -n "$_foreign_crash" ]; then
    echo "[i] 上次启动有内核崩溃（$_foreign_crash），调用栈里没有本模块，不暂停自动加载"
fi

# APatch/KernelPatch 默认不外挂 LKM：自动跳过、手动拒绝（需显式放行）
if kernelpatch_present && ! apatch_lkm_allowed && ! susfs_kernel_ready; then
    if [ "${1:-}" != "manual" ]; then
        echo "[!] APatch/KernelPatch 内核：默认不自动加载 SUSFS LKM（与 kpimg 共存有崩溃风险）"
        echo "[i] 内置 SUSFS 则无需加载；确实要试，先执行 ctl.sh allow_lkm"
        set_description "⚠️ APatch：默认不加载 SUSFS LKM（共存风险）；内置 SUSFS 或 ctl.sh allow_lkm"
        exit 0
    fi
    echo "[!] APatch/KernelPatch 内核：未放行外挂 LKM，手动操作已拒绝（先执行 ctl.sh allow_lkm）"
    set_description "⚠️ APatch：手动外挂需先 ctl.sh allow_lkm"
    exit 1
fi

# 互斥：开机与手动可能同时触发 load
if ! lock_acquire "$STATE/load.lock" 300; then
    echo "[!] 另一个 load 正在运行，跳过本次"
    exit 1
fi
# timeout(1) 用 TERM 打断时只有 EXIT trap 在 dash/mksh 下不保证执行：
# 残留 state/loading 会让 apply 在 10 分钟内一律 exit 3，残留 load.lock 会拒绝手动加载。
# 幂等清理：信号路径主动调一次，EXIT 再兜一次也不会重复释放别人的锁。
_lk_cleanup_done=0
_lk_cleanup() {
    [ "$_lk_cleanup_done" = "1" ] && return 0
    _lk_cleanup_done=1
    rm -f "$STATE/loading"
    lock_release "$STATE/load.lock"
}
trap '_lk_cleanup' EXIT
trap '_lk_cleanup; exit 143' HUP INT TERM

# 选择可用的 ksu_susfs：优先管理器自带的，缺失时用模块内置备份（不写盘）
BIN=$(ensure_susfs_bin)

# 管理器自带的二进制可能架构不符/损坏或版本过旧：本次改用模块内置版运行，不改写管理器文件。
_bak="$MODDIR/bin/ksu_susfs_good"
if [ -n "$BIN" ] && [ -x "$BIN" ] && ! susfs_bin_runnable "$BIN"; then
    if [ -x "$_bak" ] && susfs_bin_runnable "$_bak"; then
        echo "[!] $BIN 无法执行（架构 $(elf_machine "$BIN")），本次改用模块备份运行"
        echo "[i] 模块备份架构: $(elf_machine "$_bak")；不修改管理器目录下的文件"
        BIN="$_bak"
    fi
elif [ -n "$BIN" ] && [ "$BIN" != "$_bak" ] && [ -x "$_bak" ] \
     && ! susfs_bin_is_modern "$BIN" && susfs_bin_is_modern "$_bak"; then
    BIN="$_bak"
fi
echo "[i] ksu_susfs: ${BIN:-无}"

# 自动路径：若上次加载后未能完成启动，本次不再尝试
if autoload_paused && [ "$1" != "manual" ]; then
    echo "[!] 自动加载已暂停（守卫标记存在），跳过本次加载"
    set_description "⚠️ 自动加载已暂停，请在 WebUI 恢复"
    exit 0
fi

# 内核侧已有 SUSFS（LKM 已加载，或内核内置）就不再叠加
if susfs_kernel_ready; then
    rm -f "$STATE/loading"
    echo "[i] 内核侧 SUSFS 已就绪（$(susfs_kernel_kind)），跳过 LKM 加载"
    NODE_ONLY=0
    if BIN=$(select_susfs_bin); then
        echo "[i] 使用: $BIN"
        VERSION=$("$BIN" show version 2>/dev/null)
    elif susfs_node_ready; then
        echo "[!] 未找到可用的 ksu_susfs，改用 /proc/susfs_* 节点（部分能力不可用）"
        BIN=""
        VERSION="node-only"
        NODE_ONLY=1
    else
        fail "$(susfs_hint missing)（模块内也没有备份）"
    fi
    if [ "$NODE_ONLY" != "1" ] && [ -z "$VERSION" ]; then
        # 管理器自带的二进制可能与内核 susfs ABI 不匹配，先试模块备份
        _bak="$MODDIR/bin/ksu_susfs_good"
        if [ -x "$_bak" ] && [ "$BIN" != "$_bak" ]; then
            _bv=$("$_bak" show version 2>/dev/null)
            if [ -n "$_bv" ]; then
                BIN="$_bak"
                VERSION="$_bv"
                echo "[i] 当前 ksu_susfs 无法通信，改用模块备份: $BIN"
            fi
        fi
    fi
    if [ "$NODE_ONLY" != "1" ] && [ -z "$VERSION" ]; then
        echo "[!] ksu_susfs 无法通信（可能与内核 ABI 不匹配），规则由 apply 用备份尝试"
        set_description "⚠️ LKM 已加载，但 $(susfs_hint comm)"
        harden_susfs_nodes
echo 0 > "$STATE/fail_count"
        echo "=== load skip-tooling ==="
        exit 0
    fi
    echo 0 > "$STATE/fail_count"
    apply_hide_modules
    if [ "$NODE_ONLY" = "1" ]; then
        set_description "⚠️ LKM 已加载 | 节点后端（无 ksu_susfs）| 等待应用规则"
    else
        set_description "✅ LKM 已加载 | ${VERSION} | 等待应用规则"
    fi
    _cf_run 2>&1 || true
    # 内核已有 SUSFS（内置或其它模块先加载）时，同样按配置加载可选 pid_guard，避免重启后必须手动应用
    _pg_kmi=""
    _pg_fk=$(cfg_get force_kmi "" 2>/dev/null)
    case "$_pg_fk" in *[!A-Za-z0-9._-]*) _pg_fk="" ;; esac
    if [ -n "$_pg_fk" ] && [ -s "$MODDIR/lib/pid_guard/$_pg_fk/generic_pid_guard.ko" ]; then
        _pg_kmi="$_pg_fk"
    fi
    [ -n "$_pg_kmi" ] || _pg_kmi=$(cat "$STATE/.kmi" 2>/dev/null)
    if [ -z "$_pg_kmi" ] && [ -f "$MODDIR/kmi.sh" ]; then
        . "$MODDIR/kmi.sh"
        _pg_rel=$(real_kernel_release 2>/dev/null)
        [ -n "$_pg_rel" ] || _pg_rel=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
        _pg_kmi=$(select_kmi "$_pg_rel" "$MODDIR" 2>/dev/null) || _pg_kmi=""
    fi
    if [ "${1:-}" = "manual" ]; then
        if command -v timeout >/dev/null 2>&1; then
            PG_MANUAL=1 timeout 20 sh "$MODDIR/pid_guard.sh" "${_pg_kmi:-unknown}" 2>/dev/null || true
        else
            PG_MANUAL=1 sh "$MODDIR/pid_guard.sh" "${_pg_kmi:-unknown}" 2>/dev/null || true
        fi
        if [ -f "$STATE/pid_guard.loading" ] && [ -d /sys/module/generic_pid_guard ]; then
            sleep 2
            rm -f "$STATE/pid_guard.loading" 2>/dev/null
        fi
    elif command -v timeout >/dev/null 2>&1; then
        timeout 20 sh "$MODDIR/pid_guard.sh" "${_pg_kmi:-unknown}" 2>/dev/null || true
    else
        sh "$MODDIR/pid_guard.sh" "${_pg_kmi:-unknown}" 2>/dev/null || true
    fi
    load_guard_ok
    echo "[i] load 完成（耗时 $(_ld_elapsed)，kmi=${_pg_kmi:-unknown}，来源=ready）"
    echo "=== load ok ==="
    exit 0
fi

restore_config_if_missing

# 共存提示：内核里已有同族模块时，本次加载大概率撞 EEXIST/EBUSY。
# 优先 /sys/module：本模块自己会隐藏 /proc/modules 里的条目，否则这个提示永远是空的
_dl_prev=$(ls /sys/module 2>/dev/null | grep -E '^(susfs|kernelsu|ksu|kpatch|apatch|generic_pid_guard)' | head -n 6 | tr '\n' ' ')
if [ -z "$_dl_prev" ]; then
    _dl_prev=$(grep -E '^(susfs|kernelsu|ksu|kpatch|apatch|generic_pid_guard)' /proc/modules 2>/dev/null \
        | awk '{print $1"(" $3 ")"}' | head -n 6 | tr '\n' ' ')
fi
if [ -n "$_dl_prev" ]; then
    echo "[i] 注意：内核里已有相关模块：$_dl_prev"
    echo "    若这些是别的模块加载的，本次加载可能失败（EEXIST/EBUSY）；失败时会打印共存诊断"
fi

# 只有「别的 SUSFS LKM」才是硬冲突：两套 SUSFS 钩子同时挂在 svc 上会导致 panic / 开机循环。
# kernelsu / ksu / kpatch / apatch 是管理器或补丁本体，本模块就要和它们共存，不能拦。
# 名字精确排除自己的 susfs_guard_lkm（加载后 /sys/module 里必然有它）。
_dl_susfs_foreign=$(ls /sys/module 2>/dev/null | grep -E '^susfs' | grep -v '^susfs_guard_lkm$' \
    | head -n 3 | tr '\n' ' ')
if [ -n "$_dl_susfs_foreign" ]; then
    if [ "$(cfg_get coexist_force_load 0)" = "1" ]; then
        echo "[!] 检测到其它 SUSFS LKM：$_dl_susfs_foreign（已按 coexist_force_load=1 继续）"
        echo "    两套 SUSFS 钩子叠加有 panic 风险，出问题请先卸载其中一个"
    else
        echo "[!] 检测到其它 SUSFS LKM：$_dl_susfs_foreign"
        echo "    两套 SUSFS 钩子会同时挂在同一个内核上，实测会导致 panic / 开机重启循环。"
        echo "    本次拒绝加载，避免重演无限重启（issue #12）。"
        echo "    处理方式二选一："
        echo "      1) 停用另一个加载 SUSFS 的模块后重启（推荐）"
        echo "      2) 确认要共存：在 WebUI 或 config/config.ini 中设置 coexist_force_load=1 后再加载"
        pause_autoload
        fail "检测到其它 SUSFS LKM：$_dl_susfs_foreign（已阻止加载以防 panic）"
    fi
fi

# 用真实内核选 KMI：/proc/sys/kernel/osrelease 可能被本模块的 uname 伪装改写，
# 直接拿它匹配会在伪装开启时选错 .ko（例如 6.12 内核选成 android15-6.6）。
REL=$(real_kernel_release 2>/dev/null)
[ -n "$REL" ] || REL=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
[ -n "$REL" ] || fail "无法读取内核版本"
if kernel_release_spoofed; then
    echo "[!] 检测到内核版本伪装：osrelease=$(cat /proc/sys/kernel/osrelease 2>/dev/null) 真实=$REL"
    echo "[i] 按真实内核选择 KMI，避免加载不匹配的 LKM"
fi
. "$MODDIR/kmi.sh"
cfg_ensure
cfg_load
# 配置不能改变这些路径（防御任意脚本/二进制加载）
MODDIR=/data/adb/modules/susfs_allinone
CONFIG=$MODDIR/config
STATE=$MODDIR/state
force_kmi=${force_kmi:-}
# 只允许 KMI 名称字符，防止路径穿越
case "$force_kmi" in *[!A-Za-z0-9._-]*) force_kmi="" ;; esac
KMI=$(select_kmi "$REL" "$MODDIR" 2>/dev/null)
if [ -n "$force_kmi" ] && [ -s "$MODDIR/lib/susfs_guard_lkm-$force_kmi.ko" ]; then
    echo "[!] 使用强制指定的 KMI: $force_kmi"
    KMI="$force_kmi"
fi
if [ -z "$KMI" ]; then
    echo "[!] 未能匹配内核: $REL"
    echo "[i] 已打包 KMI: $(list_kmis "$MODDIR" | tr '\n' ' ')"
    echo "[i] 版本号疑似: $(guess_kmis "$REL" "$MODDIR" | tr '\n' ' ')"
    _sugg=$(suggest_kmi "$REL" "$MODDIR" 2>/dev/null)
    if [ -n "$_sugg" ]; then
        echo "[i] 按设备 SDK 推测最可能的是：$_sugg（不会自动加载，避免把不匹配的 ko 装进内核）"
    fi
    echo "[i] 可在 WebUI 配置页强制指定 KMI 后再次加载"
    set_description "⚠️ 未匹配内核 | $REL | 请在 WebUI 指定 KMI"
    # 没有尝试加载，不属于"加载后未能启动"；只清守卫，保留已有的暂停状态。
    # 但也绝不能返回 0——否则 boot-completed 会把"没加载"当成"加载成功"。
    clear_boot_guard_keep_pause
    echo "=== load skip ==="
    exit 2
fi
# 1.3.3：官方 / fork 两套 .ko，按 use_fork_lkm 选；fork 失败自动回退官方
KO_OFFICIAL="$MODDIR/lib/susfs_guard_lkm-$KMI.ko"
KO_FORK=$(lkm_fork_path "$KMI")
KO=$(lkm_pick_ko "$KMI")
[ -s "$KO_OFFICIAL" ] || fail "缺少 $KMI 的官方 LKM 文件"
[ -s "$KO" ] || fail "缺少 $KMI 的 LKM 文件"

# 内核侧限制预检：确定性不支持时直接暂停自动加载并给原因
if _KL_REASON=$(kernel_load_preflight); then
    :
else
    echo "[!] $_KL_REASON"
    pause_autoload
    fail "$_KL_REASON"
fi
echo "[i] 内核: $REL"
echo "[i] 匹配: $KMI"
echo "[i] 加载: $KO"
# 守卫判定「连续失败次数到顶 → 写 disable 并暂停自动加载」时返回 1。
# 这里以前是 exit 0：整条 rc 链（ctl/apply/action）都当成功，界面报「完成」，
# 实际内核侧一条规则都没下发、模块还被自我禁用。同文件 284/332 处同一函数用的都是 exit 1。
load_guard_begin || exit 1
rm -f "$STATE/lkm_source" "$STATE/lkm_source.boot"
_source_uncertain=0
: > "$STATE/loading"
# 加载前符号预检：本机内核缺符号时先说出来，而不是只给 errno
lkm_symbols_check "$KMI" || true

# 捕获加载输出：内核拒绝时需要给出可执行的诊断提示
if command -v timeout >/dev/null 2>&1; then
    # -k 3：超时后 3 秒强杀，避免 load.sh 被外层 timeout 直接砍掉后留下 loading/boot_guard 残留
    _ins_out=$(timeout -k 3 60 "$MODDIR/bin/susfs_insmod" -p "$KO" expose_proc=1 2>&1); rc=$?
else
    _ins_out=$("$MODDIR/bin/susfs_insmod" -p "$KO" expose_proc=1 2>&1); rc=$?
fi
printf '%s\n' "$_ins_out"
_SUSFS_KIND=""
if susfs_kernel_ready; then
    [ "$rc" = 0 ] || _source_uncertain=1
    rc=0
fi
# 1.3.3：fork 版加载失败 → 自动回退官方版（只回退一次，避免来回重试）
if [ "$rc" != "0" ] && [ "$KO" = "$KO_FORK" ] && [ -s "$KO_OFFICIAL" ]; then
    echo "[!] fork 版 LKM 加载失败，回退官方版"
    echo "[i] 如需继续用 fork 版，请查 device 侧 dmesg 与 docs/FORK.md 的兼容性说明"
    KO="$KO_OFFICIAL"
    echo "[i] 加载: $KO"
    if command -v timeout >/dev/null 2>&1; then
        _ins_out=$(timeout -k 3 60 "$MODDIR/bin/susfs_insmod" -p "$KO" expose_proc=1 2>&1); rc=$?
    else
        _ins_out=$("$MODDIR/bin/susfs_insmod" -p "$KO" expose_proc=1 2>&1); rc=$?
    fi
    printf '%s\n' "$_ins_out"
    _SUSFS_KIND=""
    if susfs_kernel_ready; then
        [ "$rc" = 0 ] || _source_uncertain=1
        rc=0
    fi
fi
if [ "$rc" != "0" ]; then
    # 精确取 errno 数字再比较：子串匹配 "errno 1" 会把 10/11/12/13/14/17/19 全误判成 EPERM
    # （EEXIST=17 就是常见的一种：模块已在，重新加载被拒）（audit-legacy2 MAJ-1）
    _ins_errno=""
    case "$_ins_out" in
        *"errno "*) _ins_errno=${_ins_out##*errno }; _ins_errno=${_ins_errno%%[!0-9]*} ;;
    esac
    case "$_ins_errno:$_ins_out" in
        13:*|*EACCES*)
            echo "[!] 内核拒绝加载模块（EACCES / Permission denied）"
            echo "    与内核版本伪造无关：这是安全策略在 finit_module 阶段直接拒绝"
            insmod_eacces_diagnose
            # EACCES 有两种可救的情况：策略按调用者身份拒绝，换一条加载通道可能放行。
            # KernelSU 的 ksud insmod 与 APatch 的 apd insmod 都走内核侧路径（后者是 jailbreak 模式），
            # 与用户态直接 finit_module 的判定不完全相同。
            _ei_tried=""
            for _ei_c in /data/adb/ksu/bin/ksud /data/adb/ksud /data/adb/ap/bin/apd; do
                [ -x "$_ei_c" ] || continue
                _ei_args="insmod $KO expose_proc=1"
                echo "[i] 尝试用 $_ei_c 加载（另一条内核侧通道）"
                # shellcheck disable=SC2086
                if command -v timeout >/dev/null 2>&1; then
                    _ei_out=$(timeout -k 3 12 "$_ei_c" $_ei_args 2>&1); _ei_rc=$?
                else
                    _ei_out=$("$_ei_c" $_ei_args 2>&1); _ei_rc=$?
                fi
                _ei_tried="$_ei_tried $_ei_c(rc=$_ei_rc)"
                printf "%s\n" "$_ei_out"
                _SUSFS_KIND=""
                if [ "$_ei_rc" = "0" ] || susfs_kernel_ready; then
                    echo "[i] 经 $_ei_c 加载成功"
                    rc=0
                    break
                fi
            done
            if [ "$rc" != "0" ]; then
                [ -n "$_ei_tried" ] && echo "[i] 已试过的通道:$_ei_tried"
                echo "[i] 以上通道都失败时，基本可以确定是内核策略（签名 / modules_disabled / lockdown），不是模块本身的问题"
            fi
            ;;
        1:*|*EPERM*)
            echo "[!] 内核拒绝加载模块（EPERM / Operation not permitted）"
            echo "    常见原因（按概率）:"
            echo "    1) /proc/sys/kernel/modules_disabled=1 —— 模块加载已被内核锁定"
            echo "    2) 内核启用了强制模块签名（CONFIG_MODULE_SIG_FORCE）"
            echo "    3) 内核 lockdown 处于 integrity/confidentiality"
            echo "    4) 管理器策略拒绝 finit_module"
            echo "[i] 可执行诊断:"
            echo "    cat /proc/sys/kernel/modules_disabled"
            echo "    cat /sys/kernel/security/lockdown 2>/dev/null"
            echo "    zcat /proc/config.gz 2>/dev/null | grep -E 'CONFIG_MODULE_SIG|CONFIG_SECURITY_LOCKDOWN'"
            echo "[i] 若 modules_disabled=1，LKM 路线不可行，需要改用内核内置 SUSFS 的版本"
            ;;
    esac
    # 部分 GKI 6.12+/锁定内核把 kallsyms 地址全部打成 0，susfs_insmod 会 fail-closed。
    # KernelSU 的 ksud insmod 走 KSU_IOCTL_LOOKUP_SYMBOLS（内核侧解析），可绕过用户态 kallsyms 限制。
    case "$_ins_out" in
        *"zero address"*|*"kptr_restrict"*|*"cannot read /proc/kallsyms"*)
            _kp_tried=""
            for _kp_c in /data/adb/ksu/bin/ksud /data/adb/ksud "$(command -v ksud 2>/dev/null)" /data/adb/ap/bin/apd; do
                [ -n "$_kp_c" ] && [ -x "$_kp_c" ] || continue
                echo "[i] kallsyms 地址不可读，回退 $_kp_c insmod（内核侧符号解析）"
                if command -v timeout >/dev/null 2>&1; then
                    _ins2=$(timeout 12 "$_kp_c" insmod "$KO" expose_proc=1 2>&1); rc2=$?
                else
                    _ins2=$("$_kp_c" insmod "$KO" expose_proc=1 2>&1); rc2=$?
                fi
                _kp_tried="$_kp_tried $_kp_c(rc=$rc2)"
                printf '%s\n' "$_ins2"
                _SUSFS_KIND=""
                if susfs_kernel_ready; then
                    [ "$rc2" = 0 ] || _source_uncertain=1
                    rc2=0
                fi
                if [ "$rc2" = "0" ]; then
                    echo "[i] $_kp_c insmod 加载成功"
                    rc=0
                    break
                else
                    echo "[!] $_kp_c insmod 也失败 (rc=$rc2)"
                fi
            done
            if [ "$rc" != "0" ] && [ -z "$_kp_tried" ]; then
                echo "[!] 未找到 ksud/apd，无法回退内核侧符号解析"
            fi
            ;;
    esac
    if [ "$rc" != "0" ]; then
        # 共存/冲突诊断：其它加载内核模块的模块、并发 insmod、内核日志关键行
        # （用户反馈：只看到「加载内核失败」，看不出是不是跟别的模块打架）
        diag_load_failure "$_ins_errno"
        _dl_hint=""
        _dl_hint=$(errno_meaning "$_ins_errno")
        fail "$(susfs_hint insmod)（errno ${_ins_errno:-?}${_dl_hint:+ · $_dl_hint}）(rc=$rc)"
    fi
fi

_actual_source=official
[ "$KO_FORK" = "$KO" ] && _actual_source=fork
[ "$_source_uncertain" = 0 ] || _actual_source=unknown
printf '%s\n' "$_actual_source" > "$STATE/lkm_source"
cat /proc/sys/kernel/random/boot_id > "$STATE/lkm_source.boot"

NODE_ONLY=0
if BIN=$(select_susfs_bin); then
    echo "[i] 使用: $BIN"
    VARIANT=$("$BIN" show variant 2>/dev/null)
    if [ -z "$VARIANT" ] && [ -x "$MODDIR/bin/ksu_susfs_good" ] && [ "$BIN" != "$MODDIR/bin/ksu_susfs_good" ]; then
        echo "[i] 当前 ksu_susfs 无法通信，切换到模块备份"
        BIN="$MODDIR/bin/ksu_susfs_good"
        VARIANT=$("$BIN" show variant 2>/dev/null)
    fi
    if [ -z "$VARIANT" ] && susfs_node_ready; then
        echo "[!] ksu_susfs 无法与内核通信，改为 /proc/susfs_* 节点后端（部分能力不可用）"
        BIN=""
        NODE_ONLY=1
    fi
    [ "$NODE_ONLY" = "1" ] || [ -n "$VARIANT" ] || fail "$(susfs_hint comm)"
elif susfs_node_ready; then
    echo "[!] 未找到可用的 ksu_susfs，改用 /proc/susfs_* 节点（部分能力不可用）"
    BIN=""
    NODE_ONLY=1
else
    fail "$(susfs_hint missing)（模块内也没有备份）"
fi
if [ "$NODE_ONLY" = "1" ]; then
    VARIANT="node"
    VERSION="node-only"
    echo "[i] variant: node（无 ksu_susfs）"
else
    VERSION=$("$BIN" show version 2>/dev/null)
    echo "[i] variant: $VARIANT"
    echo "[i] version: $VERSION"
fi
echo 0 > "$STATE/fail_count"
# 刚加载完立即收紧 /proc/susfs_* 权限（0600），避免 post-fs-data 到 boot-completed 窗口期暴露 0777
harden_susfs_nodes
# 本次是真实加载，清掉可能由"未加载时"的探测、旧 LKM 写下的能力缓存
rm -f "$STATE/caps" "$STATE/hide_sus_unsupported" "$STATE/avc_unsupported" 2>/dev/null
# LKM 重载会把 avc_su_ctx 参数恢复成默认，旧的原值记录随即过期（audit R2-1）
rm -f "$STATE/avc_orig_ctx" 2>/dev/null
# 真实 insmod 后内核里的挂载/映射注册与功能参数已清空，去重账本与快速路径标记必须一起失效
rm -f "$STATE/sus_mount_added.txt" "$STATE/sus_mount_added.txt.boot" \
      "$STATE/sus_map_added.txt" "$STATE/sus_map_added.txt.boot" \
      "$STATE/try_umount_added.txt" "$STATE/try_umount_added.txt.boot" \
      "$STATE/.apply_boot" 2>/dev/null
set_description "✅ LKM 已加载 | $KMI | ${VERSION:-unknown}"
# 可选组件：单独限时（20s 兼容开机高负载），避免把 load.sh 顶过外层 timeout
if [ "${1:-}" = "manual" ]; then
    if command -v timeout >/dev/null 2>&1; then
        PG_MANUAL=1 timeout 20 sh "$MODDIR/pid_guard.sh" "$KMI" 2>/dev/null || true
    else
        PG_MANUAL=1 sh "$MODDIR/pid_guard.sh" "$KMI" 2>/dev/null || true
    fi
    if [ -f "$STATE/pid_guard.loading" ] && [ -d /sys/module/generic_pid_guard ]; then
        sleep 2
        rm -f "$STATE/pid_guard.loading" 2>/dev/null
    fi
elif command -v timeout >/dev/null 2>&1; then
    timeout 20 sh "$MODDIR/pid_guard.sh" "$KMI" 2>/dev/null || true
else
    sh "$MODDIR/pid_guard.sh" "$KMI" 2>/dev/null || true
fi
load_guard_ok
echo "[i] load 完成（耗时 $(_ld_elapsed)，kmi=${KMI:-unknown}，来源=${LKM_SRC:-${VARIANT:-unknown}}）"
echo "=== load ok ==="
exit 0
