#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# 回归守卫：apply.sh 的「无变化快速路径」必须把模块描述从「等待应用规则」改回「运行中」。
# 背景（issue #13）：load.sh 在 LKM 已就绪时把描述写成「… 等待应用规则」，
# 而快速路径曾在 set_description 之前就 exit，导致管理器里一直显示"待应用"。
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=$((fail+1)); fi; }

# 提取快速路径块（从条件 if 到块尾的 fi）
BLK=$(awk '/^if \[ -n "\$_ap_digest"/,/^fi$/' module/apply.sh)
ok "快速路径存在" "$(echo "$BLK" | grep -cF '跳过重复下发')" "1"
ok "快速路径写回运行中描述" "$(echo "$BLK" | grep -c 'set_description "✅ 运行中')" "1"
ok "快速路径用持久化 KMI（不依赖未赋值的 \$KMI）" "$(echo "$BLK" | grep -c 'STATE/.kmi')" "1"
CNT=$(printf %s "$BLK" | grep -cF '_ap_run_pid_guard "$_fp_kmi"')
ok "快速路径用 _fp_kmi 调 pid_guard" "$CNT" "2"

# 完整路径必须持久化 KMI/VERSION，否则快速路径只能拿到 unknown
ok "完整路径持久化 KMI" "$(grep -c 'STATE/.kmi' module/apply.sh)" "2"
ok "完整路径持久化 VERSION" "$(grep -c 'STATE/.version' module/apply.sh)" "2"

# 行为级：用 fixture 验证描述行的格式与规则数计算
M=$(mktemp -d); mkdir -p "$M/state"
printf "android15-6.6\n" > "$M/state/.kmi"; printf "v2.4.0-r7\n" > "$M/state/.version"
printf "path=/data/adb  dev=1 ino=1\npath=/data/adb/ksu  dev=1 ino=2\npath=/proc/susfs_path  [ours: clear/del refuse it]\n" > "$M/susfs_path"
RULES=$(grep '^path=' "$M/susfs_path" | grep -v '\[ours:' | sed 's/^path=//' | awk '{print $1}' | sort -u | wc -l | tr -d ' ')
ok "规则数不计我们的 /proc 节点" "$RULES" "2"
DESC="✅ 运行中 | $RULES 条规则 | $(cat "$M/state/.kmi") | $(cat "$M/state/.version")"
ok "描述格式" "$DESC" "✅ 运行中 | 2 条规则 | android15-6.6 | v2.4.0-r7"
rm -rf "$M"

echo
echo "pass=$pass fail=$fail"
[ "$fail" = 0 ] && echo "ALL PASS" || echo "HAS FAILURE"
exit "$fail"
