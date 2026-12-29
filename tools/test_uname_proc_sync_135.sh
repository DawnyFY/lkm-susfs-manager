#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# 离线回归：uname 伪装与 /proc/version、/proc/sys/kernel/{osrelease,version} 自动同步
# 防止再次出现「检测到内核版本欺骗 / 伪装内核」（uname_syscall != proc_version_release）。
set -u
REPO="${1:-.}"
MOD="$REPO"
[ -f "$REPO/module/module.prop" ] && MOD="$REPO/module"
ROOT=$(dirname "$MOD")
[ -d "$ROOT/source/upstream-lkm" ] || ROOT="$REPO"

fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }

UP="$ROOT/source/upstream-lkm/kernel/susfs_uname_policy.c"
PV="$ROOT/source/upstream-lkm/kernel/proc_view.c"
PVH="$ROOT/source/upstream-lkm/kernel/proc_view.h"
PVR="$ROOT/source/upstream-lkm/kernel/proc_view_rewrite.h"

chk "proc_view.h 声明 susfs_proc_view_sync_uname" "$(grep -c '^void susfs_proc_view_sync_uname(' "$PVH")" "1"
chk "proc_view.c 定义 susfs_proc_view_sync_uname" "$(grep -c '^void susfs_proc_view_sync_uname(' "$PV")" "1"
chk "proc_view.c 含 pv_synced 状态位防止外部还原锁死" "$(grep -c 'pv_synced' "$PV")" "8"
chk "proc_view.c 回调栈缓冲收敛到 PV_RW_ARG" "$(grep -c 'char .*\[PV_RW_ARG\]' "$PV")" "5"
chk "proc_view.c 暴露 proc_view_auto_sync 参数" "$(grep -c 'module_param_named(proc_view_auto_sync,' "$PV")" "1"
chk "proc_view.c 同时处理 osrelease 与 version" "$(grep -c 'strcmp(procname, "osrelease")\|strcmp(procname, "version")' "$PV")" "2"
chk "susfs_uname_policy.c 在 set/init 中调用 susfs_proc_view_sync_uname" "$(grep -c 'susfs_proc_view_sync_uname(' "$UP")" "3"
chk "susfs_uname_policy.c 还原时关闭 uname_enabled 且不注册 hook" "$(awk '/if \(!rel_diff && !ver_diff\)/,/\}/' "$UP" | grep -c 'susfs_uname_enabled = false;\|return 0;')" "2"
chk "proc_view_rewrite.h 支持替换 Android banner 尾部 version" "$(grep -c 'last_cp != first_cp' "$PVR")" "1"

# apply.sh 顺序：apply_proc_view 必须在 8b. 伪装 uname 之后
l_uname=$(grep -n '^# 8b\. 伪装 uname' "$MOD/apply.sh" | head -n 1 | cut -d: -f1)
l_pv=$(grep -n 'apply_proc_view ||' "$MOD/apply.sh" | head -n 1 | cut -d: -f1)
order_ok=0
[ -n "$l_uname" ] && [ -n "$l_pv" ] && [ "$l_pv" -gt "$l_uname" ] && order_ok=1
chk "apply.sh 在 8b. 伪装 uname 之后调用 apply_proc_view" "$order_ok" "1"
chk "apply.sh 在 fork LKM + spoof_uname=1 时自动启用 proc_view" "$(grep -c '自动同步启用 proc_view' "$MOD/apply.sh")" "1"
chk "apply.sh 在 spoof_uname=0 时仅在已伪装时调 set_uname default" "$(grep -c 'kernel_release_spoofed || \[ -f "\$STATE/\.uname_spoofed" \]' "$MOD/apply.sh")" "1"

# common.sh：apply_proc_view 清理陈旧目标；restore_real_uname 同步关闭 proc_view；compat_check 告警
chk "common.sh apply_proc_view 在 version 为空时清空旧值" "$(awk '/^apply_proc_view\(\)/,/^}/' "$MOD/common.sh" | grep -c "printf '\\\\n' > \"\$_pvd/proc_view_version\"")" "2"
chk "common.sh restore_real_uname 同步关闭 proc_view" "$(awk '/^restore_real_uname\(\)/,/^}/' "$MOD/common.sh" | grep -c 'proc_view')" "4"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/cfg" "$TMP/mods" "$TMP/pv_off"
printf 'spoof_uname=1\nspoof_uname_release=6.18.21-fake\n' > "$TMP/cfg/config.ini"
printf '/data/adb\n' > "$TMP/cfg/sus_path.txt"

out1=$(COMPAT_MODULES_DIR="$TMP/mods" COMPAT_NEOZYGISK_DIR="$TMP/no_neo" \
    PV_PARAM_DIR="$TMP/no_pv" sh -c '
        MODDIR="$1"
        . "$MODDIR/common.sh"
        CONFIG="$2"; STATE="$2"
        compat_check
    ' _ "$MOD" "$TMP/cfg")
chk "compat_check 在官方 LKM + spoof_uname=1 时告警伪装内核风险" "$(printf '%s' "$out1" | grep -c '检测到内核版本欺骗')" "1"

printf 'enabled=1 version=1 osrelease=1\n' > "$TMP/pv_off/proc_view_status"
: > "$TMP/pv_off/proc_view"
out2=$(COMPAT_MODULES_DIR="$TMP/mods" COMPAT_NEOZYGISK_DIR="$TMP/no_neo" \
    PV_PARAM_DIR="$TMP/pv_off" sh -c '
        MODDIR="$1"
        . "$MODDIR/common.sh"
        CONFIG="$2"; STATE="$2"
        compat_check
    ' _ "$MOD" "$TMP/cfg")
chk "compat_check 在 proc_view 已启用时不告警" "$(printf '%s' "$out2" | grep -c '检测到内核版本欺骗\|proc_view 未生效')" "0"

# apply_proc_view 行为：spoof_uname_version 为空时必须清空残留的 proc_view_version
printf '6.18.21-old\n' > "$TMP/pv_off/proc_view_release"
printf '#1 OLD VER\n' > "$TMP/pv_off/proc_view_version"
printf '0\n' > "$TMP/pv_off/proc_view"
PV_PARAM_DIR="$TMP/pv_off" MODDIR="$MOD" CONFIG="$TMP/cfg" STATE="$TMP" sh -c '
    . "$MODDIR/common.sh"
    proc_view=1
    spoof_uname=1
    spoof_uname_release=6.18.21-fake
    spoof_uname_version=""
    apply_proc_view >/dev/null 2>&1
'
chk "apply_proc_view 在 spoof_uname_version 为空时清空残留值" "$(cat "$TMP/pv_off/proc_view_version" | tr -d '\n')" ""
chk "apply_proc_view 写入新的 proc_view_release" "$(cat "$TMP/pv_off/proc_view_release" | tr -d '\n')" "6.18.21-fake"

# apply_proc_view 行为：字面量 default 必须视为空值，不能把 "default" 写入 proc_view_version
printf '#1 OLD VER\n' > "$TMP/pv_off/proc_view_version"
printf '0\n' > "$TMP/pv_off/proc_view"
PV_PARAM_DIR="$TMP/pv_off" MODDIR="$MOD" CONFIG="$TMP/cfg" STATE="$TMP" sh -c '
    . "$MODDIR/common.sh"
    proc_view=1
    spoof_uname=1
    spoof_uname_release=6.18.21-fake
    spoof_uname_version=default
    apply_proc_view >/dev/null 2>&1
'
chk "apply_proc_view 将 version=default 归一化为空" "$(cat "$TMP/pv_off/proc_view_version" | tr -d '\n')" ""

# apply_proc_view 行为：已启用且目标完全一致时跳过重载
printf '1\n' > "$TMP/pv_off/proc_view"
printf '6.18.21-fake\n' > "$TMP/pv_off/proc_view_release"
printf '\n' > "$TMP/pv_off/proc_view_version"
skip_out=$(PV_PARAM_DIR="$TMP/pv_off" MODDIR="$MOD" CONFIG="$TMP/cfg" STATE="$TMP" sh -c '
    . "$MODDIR/common.sh"
    proc_view=1
    spoof_uname=1
    spoof_uname_release=6.18.21-fake
    spoof_uname_version=""
    apply_proc_view 2>&1
')
chk "apply_proc_view 目标一致时跳过重复重载" "$(printf '%s' "$skip_out" | grep -c '跳过重复重载')" "1"

# apply_proc_view 行为：超长目标（65 字符 > utsname 上限 64）必须拒绝
long_rc=0
PV_PARAM_DIR="$TMP/pv_off" MODDIR="$MOD" CONFIG="$TMP/cfg" STATE="$TMP" sh -c '
    . "$MODDIR/common.sh"
    proc_view=1
    spoof_uname=1
    spoof_uname_release=12345678901234567890123456789012345678901234567890123456789012345
    spoof_uname_version=""
    apply_proc_view >/dev/null 2>&1
' || long_rc=$?
chk "apply_proc_view 拒绝 65 字符超长 release" "$([ "$long_rc" -ne 0 ] && echo rejected || echo accepted)" "rejected"

# ctl.sh switches_apply：存量 spoof_uname=1 + proc_view=0 在 fork LKM 上不得把 proc_view 关掉
chk "ctl.sh switches_apply 自动联动 proc_view" "$(awk '/^    switches_apply\)/,/^        ;;/' "$MOD/ctl.sh" | grep -c 'spoof_uname:-0.*proc_view')" "1"

[ "$fail" = 0 ] && echo "ALL PASS"
exit "$fail"
