#!/bin/sh
# 离线测试：pid_guard.sh 的加载 / 卸载 / 失败可见 / 自隐藏
# 覆盖 G4（enabled=0 主动卸载）、G5（insmod 失败写入状态）、G6（装载后写隐藏列表）
set -u
REPO="$1"
if [ -f "$REPO/module/module.prop" ]; then REPO="$REPO/module"; fi
TMP=$(mktemp -d)
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }

MOD="$TMP/mod"
SYSMOD="$TMP/sysmod"
PROCMOD="$TMP/proc_modules"
HIDE="$TMP/hide_modules"
ARGS="$TMP/ksud.args"
mkdir -p "$MOD/config" "$MOD/state" \
    "$MOD/lib/pid_guard/android12-5.10" "$MOD/lib/pid_guard/android13-5.10" \
    "$MOD/lib/pid_guard/android13-5.15" "$MOD/lib/pid_guard/android14-5.15" \
    "$MOD/lib/pid_guard/android15-6.6" "$SYSMOD" "$TMP/bin"
cp "$REPO/pid_guard.sh" "$MOD/pid_guard.sh"
: > "$MOD/lib/pid_guard/android12-5.10/generic_pid_guard.ko"
: > "$MOD/lib/pid_guard/android13-5.10/generic_pid_guard.ko"
: > "$MOD/lib/pid_guard/android13-5.15/generic_pid_guard.ko"
: > "$MOD/lib/pid_guard/android14-5.15/generic_pid_guard.ko"
: > "$MOD/lib/pid_guard/android15-6.6/generic_pid_guard.ko"
: > "$PROCMOD"
: > "$HIDE"
: > "$ARGS"

cat > "$TMP/bin/ksud" <<'EOF'
#!/bin/sh
echo "ksud $*" >> "$KSUD_ARGS"
[ "$1" = "insmod" ] || exit 1
if [ "${FAKE_KSUD_RC:-0}" = "0" ]; then mkdir -p "$PG_SYS_MOD/generic_pid_guard"; fi
exit "${FAKE_KSUD_RC:-0}"
EOF

cat > "$TMP/bin/rmmod" <<'EOF'
#!/bin/sh
echo "rmmod $*" >> "$KSUD_ARGS"
if [ "${FAKE_RMMOD_RC:-0}" = "0" ]; then rm -rf "$PG_SYS_MOD/$1"; fi
exit "${FAKE_RMMOD_RC:-0}"
EOF
chmod +x "$TMP/bin/ksud" "$TMP/bin/rmmod"

seed() {
    printf 'enabled=%s\ntarget_uids=99000-99999\ntarget_comms=probe-*,canProbe*,ivecheck*\nexclude_comms=nqiunativecheck\n' "$1" \
        > "$MOD/config/pid_guard.conf"
    rm -f "$MOD/state/pid_guard.status" "$MOD/load.log" "$MOD/state/pid_guard.conf_hash"
    : > "$ARGS"
}
# 不重置配置与 conf_hash，用于验证连续 apply 的幂等与参数变更重载
run_keep() {
    : > "$ARGS"
    env PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
        PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" \
        FAKE_KSUD_RC="${FAKE_KSUD_RC:-0}" FAKE_RMMOD_RC="${FAKE_RMMOD_RC:-0}" \
        sh "$MOD/pid_guard.sh" "$1" >/dev/null 2>&1
    echo $?
}
# $1=enabled  $2=KMI，其余通过 FAKE_*/PG_* 环境变量控制
run() {
    seed "$1"
    env PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
        PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" \
        FAKE_KSUD_RC="${FAKE_KSUD_RC:-0}" FAKE_RMMOD_RC="${FAKE_RMMOD_RC:-0}" \
        sh "$MOD/pid_guard.sh" "$2" >/dev/null 2>&1
    echo $?
}
status() { grep -m1 '^result=' "$MOD/state/pid_guard.status" 2>/dev/null | cut -d= -f2; }
loghas() { grep -q "$1" "$MOD/load.log" 2>/dev/null && echo yes || echo no; }
ksud_calls() { grep -c "^ksud " "$ARGS" 2>/dev/null | head -1; }
hide_has() { grep -qx "add generic_pid_guard" "$HIDE" 2>/dev/null && echo yes || echo no; }
reset() { rm -rf "$SYSMOD"/*; : > "$PROCMOD"; : > "$HIDE"; : > "$ARGS"; }

# 1. enabled=0 且未加载：不碰 rmmod/ksud
reset
FAKE_KSUD_RC=0 FAKE_RMMOD_RC=0
chk "enabled=0 未加载 返回 0" "$(run 0 android15-6.6)" "0"
chk "enabled=0 未加载 结果 skipped" "$(status)" "skipped"
chk "enabled=0 未加载 不调用 ksud" "$(ksud_calls)" "0"

# 1b. enabled=0 且目标为空（新出厂默认）：静默跳过，不报 bad_conf / 拒绝日志
reset
printf 'enabled=0\ntarget_uids=\ntarget_comms=\nexclude_comms=\n' > "$MOD/config/pid_guard.conf"
rm -f "$MOD/state/pid_guard.status" "$MOD/load.log" "$MOD/state/pid_guard.conf_hash"
: > "$ARGS"
env PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
    PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" sh "$MOD/pid_guard.sh" android15-6.6 >/dev/null 2>&1
chk "enabled=0 空目标 返回 0" "$?" "0"
chk "enabled=0 空目标 结果 skipped" "$(status)" "skipped"
chk "enabled=0 空目标 不写拒绝日志" "$(loghas '不能同时为空')" "no"

# 2. enabled=0 且已加载：主动卸载（G4）
reset
mkdir -p "$SYSMOD/generic_pid_guard"
chk "enabled=0 已加载 返回 0" "$(run 0 android15-6.6)" "0"
chk "enabled=0 已加载 结果 unloaded" "$(status)" "unloaded"
chk "enabled=0 已加载 目录消失" "$([ -d "$SYSMOD/generic_pid_guard" ] && echo no || echo yes)" "yes"

# 3. enabled=0 卸载失败：状态可见（G5 同源）
reset
mkdir -p "$SYSMOD/generic_pid_guard"
FAKE_KSUD_RC=1 FAKE_RMMOD_RC=1
chk "卸载失败 返回 1" "$(run 0 android15-6.6)" "1"
chk "卸载失败 结果 unload_failed" "$(status)" "unload_failed"
FAKE_KSUD_RC=0
FAKE_RMMOD_RC=0

# 4. enabled=1 但没有该 KMI 的 ko：跳过且不报错
reset
chk "缺 ko 返回 0" "$(run 1 android14-6.1)" "0"
chk "缺 ko 结果 no_ko" "$(status)" "no_ko"
chk "缺 ko 日志有说明" "$(loghas 'no ko for KMI')" "yes"

# 5. enabled=1 首次加载：KMI 映射 + 装载后自隐藏（G6）
reset
chk "首次加载 返回 0" "$(run 1 android15-6.6)" "0"
chk "首次加载 结果 ok" "$(status)" "ok"
chk "首次加载 走 android15-6.6 的 ko" "$(grep -c 'lib/pid_guard/android15-6.6/generic_pid_guard.ko' "$ARGS")" "1"
chk "首次加载 传递四个参数（含 backend_mode=auto）" "$(grep -c 'target_uids=99000-99999 target_comms=probe-\*,canProbe\*,ivecheck\* exclude_comms=nqiunativecheck backend_mode=auto' "$ARGS")" "1"
chk "首次加载 写隐藏列表" "$(hide_has)" "yes"
chk "首次加载 日志记录已加载" "$(loghas 'pid_guard 已加载')" "yes"
chk "首次加载 不再重复 ksud 的原话" "$(loghas 'Loaded kernel module')" "no"

# 5b. 5.10 / 5.15 精确按完整 KMI 区分（绝不合并），且 auto 模式下全 KMI 优先走 fp（backend_mode=auto）
for pair_kmi in android12-5.10 android13-5.10 android13-5.15 android14-5.15; do
    reset
    chk "精确 KMI $pair_kmi 返回 0" "$(run 1 "$pair_kmi")" "0"
    chk "精确 KMI $pair_kmi 命中专属 ko" "$(grep -c "lib/pid_guard/$pair_kmi/generic_pid_guard.ko" "$ARGS")" "1"
    chk "精确 KMI $pair_kmi auto 透传 backend_mode=auto" "$(grep -c 'backend_mode=auto' "$ARGS")" "1"
done

# 5c. 显式指定 backend_mode 时按用户指定执行（覆盖 auto 策略）
reset
printf 'enabled=1\ntarget_uids=99000-99999\ntarget_comms=probe-*\nexclude_comms=\nbackend_mode=fp\n' > "$MOD/config/pid_guard.conf"
rm -f "$MOD/state/pid_guard.status" "$MOD/load.log" "$MOD/state/pid_guard.conf_hash"
: > "$ARGS"
env PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
    PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" sh "$MOD/pid_guard.sh" android14-5.15 >/dev/null 2>&1
chk "android14-5.15 显式 fp 覆盖默认策略" "$(grep -c 'backend_mode=fp' "$ARGS")" "1"

reset
printf 'enabled=1\ntarget_uids=99000-99999\ntarget_comms=probe-*\nexclude_comms=\nbackend_mode=kretprobe\n' > "$MOD/config/pid_guard.conf"
rm -f "$MOD/state/pid_guard.status" "$MOD/load.log" "$MOD/state/pid_guard.conf_hash"
: > "$ARGS"
env PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
    PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" sh "$MOD/pid_guard.sh" android15-6.6 >/dev/null 2>&1
chk "android15-6.6 显式 kretprobe 覆盖默认策略" "$(grep -c 'backend_mode=kretprobe' "$ARGS")" "1"

# 6. 同一份配置再次 apply：幂等，不重复 insmod
reset
chk "同配置首次 返回 0" "$(run 1 android15-6.6)" "0"
chk "同配置再次 返回 0" "$(run_keep android15-6.6)" "0"
chk "同配置再次 不调用 ksud" "$(ksud_calls)" "0"
chk "同配置再次 仍写隐藏列表" "$(hide_has)" "yes"
chk "同配置再次 结果 ok" "$(status)" "ok"

# 6b. 参数变更：就地重载（先卸载再按新参数 insmod），不必重启
printf 'enabled=1\ntarget_uids=98000-98999\ntarget_comms=probe-*\nexclude_comms=nqiunativecheck\n' \
    > "$MOD/config/pid_guard.conf"
chk "参数变更 返回 0" "$(run_keep android15-6.6)" "0"
chk "参数变更 只有一次 insmod" "$(ksud_calls)" "1"
chk "参数变更 覆盖旧模块" "$(grep -c '^rmmod generic_pid_guard' "$ARGS")" "1"
chk "参数变更 使用新参数" "$(grep -c 'target_uids=98000-98999' "$ARGS")" "1"
chk "参数变更 结果 ok" "$(status)" "ok"

# 7. insmod 失败：写入 failed 而不是静默吞掉（G5）
reset
FAKE_KSUD_RC=1
chk "insmod 失败 返回 1" "$(run 1 android15-6.6)" "1"
chk "insmod 失败 结果 failed" "$(status)" "failed"
chk "insmod 失败 日志可见" "$(loghas 'insmod 失败')" "yes"
chk "insmod 失败 不写隐藏列表" "$(hide_has)" "no"
chk "insmod 失败 不留 conf_hash" "$([ -f "$MOD/state/pid_guard.conf_hash" ] && echo yes || echo no)" "no"
FAKE_KSUD_RC=0

# 8. 没有配置文件：静默退出
reset
rm -f "$MOD/config/pid_guard.conf"
env PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
    PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" sh "$MOD/pid_guard.sh" android15-6.6 >/dev/null 2>&1
chk "无配置 返回 0" "$?" "0"

# 9. 配置写入校验（pid_guard_ctl.sh）：空格 / 裸 * / 元字符 / 非法 enabled 都要拒绝
cp "$REPO/pid_guard_ctl.sh" "$MOD/pid_guard_ctl.sh"
b64() { printf '%s' "$1" | base64 | tr -d '\n'; }
setpg() { sh "$MOD/pid_guard_ctl.sh" set_b64 "$(b64 "$1")" 2>&1; }
good='enabled=1
target_uids=99000-99999
target_comms=probe-*,canProbe*
exclude_comms=nqiunativecheck'
chk "合法配置写入成功" "$(setpg "$good")" "saved"
chk "合法配置已落盘" "$(grep -c '^target_comms=probe-\*,canProbe\*$' "$MOD/config/pid_guard.conf")" "1"
chk "带空格被拒绝" "$(setpg 'enabled=1
target_uids=99000-99999
target_comms=probe-*, canProbe*
exclude_comms=')" "rejected: target_comms illegal char / empty item / space"
chk "拒绝后旧配置未被覆盖" "$(grep -c '^target_comms=probe-\*,canProbe\*$' "$MOD/config/pid_guard.conf")" "1"
chk "关闭态空目标允许保存" "$(setpg 'enabled=0
target_uids=
target_comms=
exclude_comms=')" "saved"
chk "裸 * 被拒绝" "$(setpg 'enabled=1
target_uids=99000
target_comms=*
exclude_comms=')" "rejected: comm wildcard * only allowed as a trailing *"
chk "命令替换被拒绝" "$(setpg 'enabled=1
target_uids=99000
target_comms=$(reboot)
exclude_comms=')" "rejected: target_comms illegal char / empty item / space"
chk "UID 里带 * 被拒绝" "$(setpg 'enabled=1
target_uids=99*
target_comms=probe-*
exclude_comms=')" "rejected: target_uids must be digits or digits-digits"
chk "UID 非数字被拒绝" "$(setpg 'enabled=1
target_uids=abc
target_comms=probe-*
exclude_comms=')" "rejected: target_uids must be digits or digits-digits"
chk "UID 倒序范围被拒绝" "$(setpg 'enabled=1
target_uids=99999-99000
target_comms=probe-*
exclude_comms=')" "rejected: target_uids must be digits or digits-digits"
chk "UID 越界被拒绝" "$(setpg 'enabled=1
target_uids=4294967296
target_comms=probe-*
exclude_comms=')" "rejected: target_uids must be digits or digits-digits"
chk "UID 与 comm 同时为空被拒绝" "$(setpg 'enabled=1
target_uids=
target_comms=
exclude_comms=')" "rejected: target_uids and target_comms cannot both be empty"
chk "enabled 非法被拒绝" "$(setpg 'enabled=2
target_uids=99000
target_comms=probe-*
exclude_comms=')" "rejected: enabled must be 0 or 1"
for bm in auto fp kretprobe; do
    chk "写入口放行合法 backend_mode=$bm" "$(setpg "enabled=1
target_uids=99000
target_comms=probe-*
exclude_comms=
backend_mode=$bm")" "saved"
done
chk "写入口拒绝非法 backend_mode" "$(setpg 'enabled=1
target_uids=99000
target_comms=probe-*
exclude_comms=
backend_mode=bogus')" "rejected: backend_mode must be auto, fp, or kretprobe"
reset
printf 'enabled=1\ntarget_uids=99000\ntarget_comms=probe-*\nexclude_comms=\nbackend_mode=bogus\n' > "$MOD/config/pid_guard.conf"
rm -f "$MOD/state/pid_guard.status" "$MOD/load.log" "$MOD/state/pid_guard.conf_hash"
env PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
    PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" sh "$MOD/pid_guard.sh" android15-6.6 >/dev/null 2>&1
chk "读取侧拒绝非法 backend_mode" "$(status)" "bad_conf"

# 9b. 过宽通配符拒绝（写入口 pid_guard_ctl.sh 与读取侧 pid_guard.sh）
for bad_pos in '*a*' 'probe**' 'p*obe'; do
    chk "写入口拒绝非法位置通配 $bad_pos" "$(setpg "enabled=1
target_uids=
target_comms=$bad_pos
exclude_comms=")" "rejected: comm wildcard * only allowed as a trailing *"
done
for bad_broad in 'a*' 'sh*' 'com*' 'app*' '----*' 'a---*' 'com.*' 'COM.*' 'android.*' 'system_*' 'app_*' 'zygote*' 'kworker*' 'com.example.probe*'; do
    chk "写入口拒绝过宽通配 $bad_broad" "$(setpg "enabled=1
target_uids=
target_comms=$bad_broad
exclude_comms=")" "rejected: comm wildcard prefix too broad (min 4 chars, >=3 alnum, non-generic)"
done
for good_comm in 'probe-*' 'canProbe*' 'ivecheck*' 'com.foo*' 'sh'; do
    chk "写入口放行合法 comm $good_comm" "$(setpg "enabled=1
target_uids=
target_comms=$good_comm
exclude_comms=")" "saved"
done
for bad_broad in 'a*' 'sh*' 'com.*' 'system_*' 'app_*' '----*' 'android.*' 'zygote*'; do
    reset
    printf 'enabled=1\ntarget_uids=\ntarget_comms=%s\nexclude_comms=\n' "$bad_broad" > "$MOD/config/pid_guard.conf"
    rm -f "$MOD/state/pid_guard.status" "$MOD/load.log" "$MOD/state/pid_guard.conf_hash"
    env PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
        PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" sh "$MOD/pid_guard.sh" android15-6.6 >/dev/null 2>&1
    chk "读取侧拒绝过宽通配 $bad_broad" "$(status)" "bad_conf"
done

# 10. 读取侧：即使有人手改 conf，也不 source、不执行 $(...)
reset
printf 'enabled=1\ntarget_uids=99000-99999\ntarget_comms=$(touch %s/PWNED)\nexclude_comms=\n' "$TMP" \
    > "$MOD/config/pid_guard.conf"
rm -f "$TMP/PWNED"
env PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
    PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" sh "$MOD/pid_guard.sh" android15-6.6 >/dev/null 2>&1
chk "读取侧不执行命令替换" "$([ -e "$TMP/PWNED" ] && echo yes || echo no)" "no"
chk "读取侧结果 bad_conf" "$(status)" "bad_conf"
chk "读取侧不 insmod" "$(ksud_calls)" "0"

# 11. count_matched 行为验证（模拟 /proc/[0-9]*/status：comm 前缀 / UID 段 / 排除 / 含空格 comm）
reset
FPROC="$TMP/fakeproc"
mkdir -p "$FPROC/101" "$FPROC/102" "$FPROC/103" "$FPROC/104" "$FPROC/105"
printf 'Name:\tprobe-leaf\nUid:\t10000\t10000\t10000\t10000\n' > "$FPROC/101/status"
printf 'Name:\tapp_isolated\nUid:\t99012\t99012\t99012\t99012\n' > "$FPROC/102/status"
printf 'Name:\tnqiunativecheck\nUid:\t99013\t99013\t99013\t99013\n' > "$FPROC/103/status"
printf 'Name:\tSurge kthread\nUid:\t0\t0\t0\t0\n' > "$FPROC/104/status"
printf 'Name:\tcanProbeTest\nUid:\t10234\t10234\t10234\t10234\n' > "$FPROC/105/status"
seed 1
rm -f "$MOD/state/pid_guard.matched"
env PG_PROC="$FPROC" PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
    PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" sh "$MOD/pid_guard.sh" android15-6.6 >/dev/null 2>&1
chk "count_matched 精确统计（命中 101/102/105，排除 103，忽略 104）" "$(sed -n 's/^matched=//p' "$MOD/state/pid_guard.status")" "3"

# 12. 独立防崩溃循环守卫：跨 boot 遗留 pid_guard.loading -> 自动暂停；PG_MANUAL=1 / enabled=0 可恢复
reset
seed 1
FAKEBID="$TMP/boot_id"
printf 'boot-2\n' > "$FAKEBID"
printf 'boot-1\n' > "$MOD/state/pid_guard.loading"
rm -f "$MOD/state/pid_guard.paused" "$MOD/state/pid_guard.status" "$MOD/load.log" "$MOD/state/pid_guard.conf_hash"
: > "$ARGS"
env PG_BOOT_ID_FILE="$FAKEBID" PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
    PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" sh "$MOD/pid_guard.sh" android12-5.10 >/dev/null 2>&1
chk "跨 boot 遗留 loading 自动暂停" "$(status)" "paused"
chk "自动暂停不执行 insmod" "$(ksud_calls)" "0"
chk "自动暂停已落盘 paused 标记" "$([ -f "$MOD/state/pid_guard.paused" ] && echo yes || echo no)" "yes"

env PG_BOOT_ID_FILE="$FAKEBID" PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
    PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" sh "$MOD/pid_guard.sh" android12-5.10 >/dev/null 2>&1
chk "已暂停后再次自动加载仍保持 paused" "$(status)" "paused"
chk "已暂停后仍不执行 insmod" "$(ksud_calls)" "0"

env PG_MANUAL=1 PG_BOOT_ID_FILE="$FAKEBID" PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
    PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" sh "$MOD/pid_guard.sh" android12-5.10 >/dev/null 2>&1
chk "PG_MANUAL=1 清除 paused 并重新加载" "$(status)" "ok"
chk "PG_MANUAL=1 确实调用了 insmod" "$(ksud_calls)" "1"
chk "PG_MANUAL=1 已移除 paused 标记" "$([ -f "$MOD/state/pid_guard.paused" ] && echo yes || echo no)" "no"
chk "加载前已写入当前 boot_id 的 loading 标记" "$(cat "$MOD/state/pid_guard.loading" 2>/dev/null)" "boot-2"

: > "$MOD/state/pid_guard.paused"
seed 0
env PG_BOOT_ID_FILE="$FAKEBID" PG_SYS_MOD="$SYSMOD" PG_PROC_MODULES="$PROCMOD" PG_HIDE_LIST="$HIDE" PG_KSUD="$TMP/bin/ksud" \
    PATH="$TMP/bin:$PATH" KSUD_ARGS="$ARGS" sh "$MOD/pid_guard.sh" android12-5.10 >/dev/null 2>&1
chk "enabled=0 清除 paused 与 loading 标记" "$([ ! -f "$MOD/state/pid_guard.paused" ] && [ ! -f "$MOD/state/pid_guard.loading" ] && echo yes || echo no)" "yes"

# 13. 静态回归：手动路径（apply.sh/load.sh/ctl.sh）清除 loading；load/ctl/boot-completed/service 尊重 force_kmi
chk "apply.sh 含 _ap_run_pid_guard 且手动模式清 loading" "$(grep -c 'PG_MANUAL=1 sh "\$MODDIR/pid_guard.sh"' "$REPO/apply.sh")" "1"
chk "load.sh 手动路径传 PG_MANUAL=1 并清 loading" "$(grep -c 'PG_MANUAL=1' "$REPO/load.sh")" "4"
chk "load.sh 早退分支优先读 force_kmi" "$(grep -c '_pg_fk=\$(cfg_get force_kmi' "$REPO/load.sh")" "1"
chk "ctl.sh pid_guard_reload 优先读 force_kmi" "$(grep -c '_pg_fk=\$(cfg_get force_kmi' "$REPO/ctl.sh")" "1"
chk "boot-completed.sh 优先读 force_kmi" "$(grep -c '_bc_fk=\$(cfg_get force_kmi' "$REPO/boot-completed.sh")" "1"
chk "service.sh 优先读 force_kmi" "$(grep -c '_sv_fk=\$(cfg_get force_kmi' "$REPO/service.sh")" "1"

rm -rf "$TMP"
exit "$fail"
