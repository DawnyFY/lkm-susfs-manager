#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# 离线回归：模块日志去 NUL、按需裁剪、stats.log 时间戳/防膨胀、分区输出、导出回退 .1、降噪与汇总
set -u
REPO="${1:-.}"
MOD="$REPO"
[ -f "$REPO/module/module.prop" ] && MOD="$REPO/module"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
M="$TMP/mod"
PSTORE="$TMP/pstore"
mkdir -p "$M/state" "$M/config" "$M/lib" "$PSTORE"
sed "s#/data/adb/modules/susfs_allinone#$M#g" "$MOD/ctl.sh" > "$M/ctl.sh"
sed "s#/data/adb/modules/susfs_allinone#$M#g" "$MOD/common.sh" > "$M/common.sh"
printf '%s\n' "id=susfs_allinone" "version=1.3.5" "versionCode=27" > "$M/module.prop"

fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }

# 1. log_trim_file 清洗 NUL 且不重复改写干净小文件
printf 'clean line\n' > "$M/clean.log"
before_sz=$(wc -c < "$M/clean.log" | tr -d ' ')
MODDIR="$M" STATE="$M/state" sh -c '. "$MODDIR/common.sh"; log_trim_file "$MODDIR/clean.log" 65536 200'
chk "log_trim_file 保留干净小文件" "$(wc -c < "$M/clean.log" | tr -d ' ')" "$before_sz"

printf 'line1\0\0\nline2\n\0\0' > "$M/nul.log"
MODDIR="$M" STATE="$M/state" sh -c '. "$MODDIR/common.sh"; log_trim_file "$MODDIR/nul.log" 65536 200'
chk "log_trim_file 清除 NUL 字节" "$(python3 -c 'import sys; print(open(sys.argv[1],"rb").read().count(0))' "$M/nul.log")" "0"

# 2. stats_log 时间戳 + 32 KB 防膨胀
awk 'BEGIN{for(i=1;i<=1200;i++) printf "old stats line %04d xxxxxxxxxxxxxxxxxxxxxxxxx\n", i}' > "$M/state/stats.log"
MODDIR="$M" STATE="$M/state" sh -c '. "$MODDIR/common.sh"; stats_log "hello stats"'
chk "stats_log 裁剪后 <= 32768 B" "$([ "$(wc -c < "$M/state/stats.log" | tr -d ' ')" -le 32768 ] && echo ok || echo big)" "ok"
chk "stats_log 追加带时间戳" "$(tail -n 1 "$M/state/stats.log" | grep -c '^\[.*\] hello stats$')" "1"

# 3. clear_stale_state_on_upgrade 首次安装文案与时间戳
rm -f "$M/state/last_version" "$M/load.log"
MODDIR="$M" STATE="$M/state" sh -c '. "$MODDIR/common.sh"; clear_stale_state_on_upgrade'
chk "首次安装升级日志含 首次安装 -> 1.3.5" "$(grep -c '首次安装 -> 1.3.5' "$M/load.log")" "1"
chk "首次安装升级日志含时间戳" "$(grep -c '^=== \[' "$M/load.log")" "1"

# 4. ctl.sh log 分区输出且零 NUL
printf '=== SUSFS 管理器 load 2026-12-29 12:00:00 ===\n[i] load ok\0\0\n' > "$M/load.log"
printf '=== apply 2026-12-29 12:00:01 ===\n[+] sus_path /data/adb\0\n=== apply ok ===\n' > "$M/apply.log"
printf '# captured 2026-12-29 12:00:00\nWARNING: test dmesg\n' > "$M/state/crash_dmesg.txt"
MODDIR="$M" PSTORE_DIR="$PSTORE" sh "$M/ctl.sh" log > "$TMP/log_all.txt" 2>/dev/null
chk "ctl.sh log 含 4 个标准分区" "$(grep -cE '^===== (load\.log|apply\.log|crash|stats\.log) =====$' "$TMP/log_all.txt")" "4"
chk "ctl.sh log 输出零 NUL" "$(python3 -c 'import sys; print(open(sys.argv[1],"rb").read().count(0))' "$TMP/log_all.txt")" "0"
chk "ctl.sh log crash 段含 crash_dmesg" "$(grep -c 'WARNING: test dmesg' "$TMP/log_all.txt")" "1"

# 5. ctl.sh loadstatus 在 load.log 含 NUL 时仍能识别原因和 lastrun
printf '=== SUSFS 管理器 load 2026-12-29 12:00:00 ===\n[!] susfs_insmod 失败 rc=8\0\0\n' > "$M/load.log"
ls_out=$(MODDIR="$M" sh "$M/ctl.sh" loadstatus 2>/dev/null)
chk "loadstatus 含 NUL 时仍识别 insmod_failed" "$(printf '%s\n' "$ls_out" | grep -c 'result=insmod_failed')" "1"
chk "loadstatus 含 NUL 时仍提取 lastrun" "$(printf '%s\n' "$ls_out" | grep -c 'susfs_insmod 失败')" "2"

# 6. ctl.sh export_log：清理后自动附带 .1 备份，含 crash_dmesg 与 stats.log，零 NUL
mkdir -p "$TMP/exp"
sed "s#/sdcard/Download#$TMP/exp#g" "$M/ctl.sh" > "$M/ctl_exp.sh"
mv -f "$M/load.log" "$M/load.log.1"
printf '=== load.log 已被清理 2026-12-29 12:01:00 ===\n' > "$M/load.log"
exp_path=$(MODDIR="$M" PSTORE_DIR="$PSTORE" sh "$M/ctl_exp.sh" export_log 2>/dev/null | tail -n 1)
if [ -f "$exp_path" ]; then
    chk "export_log 清理后回退附带 load.log.1" "$(grep -c '===== load.log.1' "$exp_path")" "1"
    chk "export_log 含 crash_dmesg.txt 段" "$(grep -c '===== crash_dmesg.txt' "$exp_path")" "1"
    chk "export_log 含 stats.log 段" "$(grep -c '===== stats.log' "$exp_path")" "1"
    chk "export_log 零 NUL 字节" "$(python3 -c 'import sys; print(open(sys.argv[1],"rb").read().count(0))' "$exp_path")" "0"
    rm -f "$exp_path"
else
    chk "export_log 生成文件" "missing" "exists"
fi

# 7. 静态回归：apply.sh 含折叠降噪与汇总，pid_guard.sh log 带时间戳
chk "apply.sh 折叠 sus_path 已存在行" "$(grep -c 'sus_path: 已有 \$_sp_kept 条规则保持不变' "$MOD/apply.sh")" "1"
chk "apply.sh 汇总无命中跳过" "$(grep -c '无命中跳过: \$_ap_skips' "$MOD/apply.sh")" "1"
chk "apply.sh 输出结构化耗时汇总" "$(grep -c 'echo "\[i\] 汇总: 规则=' "$MOD/apply.sh")" "3"
chk "pid_guard.sh log 带时间戳" "$(grep -c 'now_stamp)" "\$1"' "$MOD/pid_guard.sh")" "1"

[ "$fail" = 0 ] && echo "ALL PASS" || echo "HAS FAILURE"
exit "$fail"
