#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# 2026-12-23 老功能专项维护回归：
# 1) reset_defaults 默认关闭 avc_spoof、含 1.3.x 键、无 toybox 不支持的 head -n -3
# 2) detect_self 使用 POSIX [[:space:]] 统计 sus_path_rules（非 \s）
# 3) save_apply 过滤 [ours: 节点、不虚增规则数
# 4) post-fs-data 超时 >= 60s（不提前截断 susfs_insmod -p）
# 5) watchdog 在 boot-completed.sh（KSU/APatch）与 service.sh（Magisk）均接入
# 6) customize.sh 升级保留 migrated_avc_132；Wizard 默认关闭 avc_spoof
set -u
REPO="${1:-.}"
[ -f "$REPO/module/module.prop" ] || REPO="$REPO/.."
MOD="$REPO/module"
[ -f "$MOD/module.prop" ] || { echo "FAIL: module dir not found: $1"; exit 1; }

fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }

T=$(mktemp -d)
mkdir -p "$T/config" "$T/state"
sed "s#/data/adb/modules/susfs_allinone#$T#g" "$MOD/ctl.sh" > "$T/ctl.sh"
sed "s#/data/adb/modules/susfs_allinone#$T#g" "$MOD/common.sh" > "$T/common.sh"
printf 'id=susfs_allinone\nversion=1.3.4-dev\nversionCode=26\n' > "$T/module.prop"
printf 'auto_load=1\nanonymous_stats=0\navc_spoof=1\n' > "$T/config/config.ini"

# 1) reset_defaults 行为与备份轮转（创建 5 个旧备份，reset 后只留 3 个）
for i in 1 2 3 4 5; do mkdir -p "$T/config.bak.20260101-00000$i"; done
sh "$T/ctl.sh" reset_defaults >/dev/null 2>&1
chk "reset_defaults 写入 avc_spoof=0" "$(grep '^avc_spoof=' "$T/config/config.ini")" "avc_spoof=0"
chk "reset_defaults 保留 anonymous_stats=0" "$(grep '^anonymous_stats=' "$T/config/config.ini")" "anonymous_stats=0"
chk "reset_defaults 含 watchdog_minutes=0" "$(grep -c '^watchdog_minutes=0$' "$T/config/config.ini")" "1"
chk "reset_defaults 含 hidden_apps=" "$(grep -c '^hidden_apps=$' "$T/config/config.ini")" "1"
chk "reset_defaults 备份轮转仅留 3 份" "$(ls -1d "$T"/config.bak.* 2>/dev/null | wc -l | tr -d ' ')" "3"
chk "ctl.sh 不再用 head -n -3" "$(grep -c 'head -n -3' "$MOD/ctl.sh")" "0"

# 2) detect_self 正确统计 sus_path_rules（含注释/空行/尾斜杠）
printf '# comment\n\n/data/adb/\n/data/local/tmp\n' > "$T/config/sus_path.txt"
ds_out=$(sh "$T/ctl.sh" detect_self 2>/dev/null)
chk "detect_self 规则数准确" "$(printf '%s\n' "$ds_out" | sed -n 's/^sus_path_rules=//p')" "2"
chk "detect_self 识别尾斜杠 /data/adb/" "$(printf '%s\n' "$ds_out" | sed -n 's/^hides_data_adb=//p')" "yes"

# 3) save_apply 过滤 [ours:
chk "save_apply 过滤 [ours: 节点" "$(awk '/^    save_apply\)/,/^        ;;/' "$MOD/ctl.sh" | grep -c '\[ours:')" "1"

# 4) post-fs-data 超时 >= 75s
chk "post-fs-data 不再 30s 截断 load.sh" "$(grep -c 'timeout -k 3 75' "$MOD/post-fs-data.sh")" "1"

# 5) watchdog 覆盖 KSU/APatch 与 Magisk
chk "boot-completed 启动 watchdog" "$(grep -c 'start_lkm_watchdog' "$MOD/boot-completed.sh")" "1"
chk "service 启动 watchdog" "$(grep -c 'start_lkm_watchdog' "$MOD/service.sh")" "1"
chk "common 定义 start_lkm_watchdog" "$(grep -c '^start_lkm_watchdog()' "$MOD/common.sh")" "1"

# 6) customize.sh 与 Wizard 同步
chk "customize.sh 升级保留 migrated_avc_132" "$(grep -c 'migrated_avc_132' "$MOD/customize.sh")" "1"
chk "Wizard avc_spoof 默认关闭" "$(grep -c '{ key: "avc_spoof", on: false, risk: true }' "$REPO/webui/src/components/Wizard.vue")" "1"

# 7) backend_probe 不再用未初始化的 _PG_HIDDEN
chk "backend_probe 无未初始化 _PG_HIDDEN" "$(awk '/^    backend_probe\)/,/^        ;;/' "$MOD/ctl.sh" | grep -c '_PG_HIDDEN')" "0"

# 8) 第二波维护回归
chk "load.sh 不再给错误的 ctl.sh set_config coexist_force_load=1 命令" "$(grep -c 'ctl.sh set_config coexist_force_load=1' "$MOD/load.sh")" "0"
chk "load.sh 刚加载后立即收紧节点权限" "$(grep -c 'harden_susfs_nodes' "$MOD/load.sh")" "2"
chk "backup_config/restore 涵盖 prop_spoof.conf" "$(grep -c 'prop_spoof\.conf' "$MOD/common.sh")" "5"
chk "hide_mounts_has 归一化尾斜杠" "$(MODDIR="$T" STATE="$T/state" HIDE_MOUNTS_NODE="$T/hm" sh -c 'printf "prefixes: /data/adb/\n" > "'"$T"'/hm"; . "'"$MOD"'/common.sh" >/dev/null 2>&1; hide_mounts_has /data/adb && echo YES || echo NO')" "YES"
chk "pid_guard_ctl 接受 CRLF 换行配置" "$(printf 'enabled=1\r\ntarget_uids=99000-99999\r\ntarget_comms=probe-*\r\nexclude_comms=\r\n' | base64 | tr -d '\n' | { read b; TMP_PG=$(mktemp -d); mkdir -p "$TMP_PG/config"; cp "$MOD/pid_guard_ctl.sh" "$TMP_PG/"; sh "$TMP_PG/pid_guard_ctl.sh" set_b64 "$b" 2>&1; rm -rf "$TMP_PG"; })" "saved"
chk "pid_guard.sh 回退读取 real_uname.txt" "$(grep -c '\$STATE/real_uname\.txt' "$MOD/pid_guard.sh")" "1"
chk "kmi.sh suggest_kmi 默认回退 MODDIR" "$(grep -c '_sk_dir=\${2:-\${MODDIR:-.}}' "$MOD/kmi.sh")" "1"

# 9) PID 隐藏开机自动应用 4 项兜底回归
chk "load.sh 内核已就绪分支与新鲜加载分支均调 pid_guard" "$(grep -c 'timeout 20 sh "\$MODDIR/pid_guard.sh"' "$MOD/load.sh")" "2"
chk "pid_guard.sh 先落盘 ok 状态再统计 count_matched" "$(grep -c '^write_status ok "\$KMI_FULL" "\$SHORT" 0 "" "\$_pg_be"$' "$MOD/pid_guard.sh")" "1"
chk "pid_guard.sh 兼容 /data/adb/ksud 与 insmod 回退" "$(grep -c 'PG_LOADER="insmod"' "$MOD/pid_guard.sh")" "1"
chk "boot-completed.sh 独立兜底 pid_guard" "$(grep -c '_bc_ensure_pid_guard' "$MOD/boot-completed.sh")" "4"
chk "service.sh 独立兜底 pid_guard" "$(grep -c '_sv_ensure_pid_guard' "$MOD/service.sh")" "4"

# 10) 保存/应用速度与 UI 优化回归
chk "strip_comment 零 fork 处理普通路径与行内注释" "$(MODDIR="$T" CONFIG="$T/config" STATE="$T/state" sh -c '. "'"$MOD"'/common.sh" >/dev/null 2>&1; printf "%s|%s|%s" "$(strip_comment "  /data/adb  ")" "$(strip_comment "# full comment")" "$(strip_comment "/data/local/tmp # inline")"')" "/data/adb||/data/local/tmp"
chk "is_detection_app_path 零 fork 命中 skip_hide" "$(MODDIR="$T" CONFIG="$T/config" STATE="$T/state" sh -c 'printf "# hdr\nduckdetector\n" > "'"$T"'/config/skip_hide.txt"; . "'"$MOD"'/common.sh" >/dev/null 2>&1; is_detection_app_path /data/data/com.foo.DuckDetector/files && echo HIT || echo MISS')" "HIT"
chk "apply.sh 同次 boot 快速路径追踪 .apply_boot" "$(grep -c '\.apply_boot' "$MOD/apply.sh")" "2"
chk "load.sh 重载 LKM 清理 .apply_boot 避免快速路径误跳" "$(grep -c '"\$STATE/\.apply_boot"' "$MOD/load.sh")" "1"
chk "save_apply 返回实时内核开关状态免去前端二次 status" "$(awk '/^    save_apply\)/,/^        ;;/' "$MOD/ctl.sh" | grep -c 'kernel_bl_hide_status=')" "1"
chk "ConfigTab prop-live 位于 prop_spoof 下方而非 proc_view 下方" "$(awk '/data-testid="prop_spoof"/{p=NR} /data-testid="prop-live"/{l=NR} /data-testid="proc_view"/{v=NR} END{print (p>0 && l>p && l<v) ? "OK" : "BAD"}' "$REPO/webui/src/components/ConfigTab.vue")" "OK"

# 11) generic_pid_guard FP hook 优化回归
PGC="$REPO/source/generic_pid_guard/generic_pid_guard.c"
chk "generic_pid_guard 使用 sys_call_table FP wrapper" "$(grep -c 'static __nocfi noinline long gp_wrap_getppid' "$PGC")" "1"
chk "generic_pid_guard 使用 O(1) fast-reject 过滤" "$(grep -c 'static __always_inline bool is_target_fast' "$PGC")" "1"
chk "generic_pid_guard 仅在初始化期临时 probe 并立刻 unregister_kprobe" "$(grep -c 'unregister_kprobe(&kp);' "$PGC")" "1"
chk "generic_pid_guard 暴露 0440 backend 参数" "$(grep -c 'module_param_string(backend, param_backend, sizeof(param_backend), 0440);' "$PGC")" "1"
chk "generic_pid_guard 暴露 0440 backend_mode 参数" "$(grep -c 'module_param_string(backend_mode, param_backend_mode, sizeof(param_backend_mode), 0440);' "$PGC")" "1"
chk "generic_pid_guard 含 pg_verify_task_layout 装载期 ABI 自检" "$(grep -c '^static int pg_verify_task_layout(void)$' "$PGC")" "1"
chk "generic_pid_guard 含 6.1+ kCFI typeid 校验" "$(grep -c 'report_cfi_failure' "$PGC")" "1"
chk "generic_pid_guard COMM_LEN=TASK_COMM_LEN 且用 strncmp 防越界" "$(grep -c '^#define COMM_LEN TASK_COMM_LEN$' "$PGC")-$(grep -c 'strncmp(comm, p->str, p->len)' "$PGC")-$(grep -c 'memcmp(comm,' "$PGC")" "1-1-0"
chk "generic_pid_guard parse_uids 校验 U32_MAX 防回绕" "$(grep -c 'lo <= U32_MAX && hi <= U32_MAX' "$PGC")" "1"
chk "generic_pid_guard wrapper 显式携带 bti c (hint #34)" "$(grep -c 'hint #34' "$PGC")" "2"
chk "apply.sh 快速路径读 pid_guard.conf 剥离 CR" "$(grep -c '_pv=\${_pv%"\$_CFG_CR"}' "$MOD/apply.sh")" "1"
chk "cfg_ensure_missing_keys 不把注释行误判为已存在键" "$(T_CFG=$(mktemp -d); printf 'id=susfs_allinone\n' > "$T_CFG/module.prop"; mkdir -p "$T_CFG/config"; printf 'avc_spoof=0\n' > "$T_CFG/config/config.ini.default"; printf '# avc_spoof=1\n' > "$T_CFG/config/config.ini"; MODDIR="$T_CFG" CONFIG="$T_CFG/config" STATE="$T_CFG/state" sh -c '. "'"$MOD"'/common.sh" >/dev/null 2>&1; cfg_ensure_missing_keys >/dev/null 2>&1'; grep -c '^avc_spoof=0$' "$T_CFG/config/config.ini"; rm -rf "$T_CFG")" "1"

rm -rf "$T"
[ "$fail" = 0 ] && echo "ALL PASS"
exit "$fail"
