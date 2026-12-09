#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# 回归守卫：检测到「别的 SUSFS LKM」时必须拒绝加载（issue #12 的无限重启）。
# 但 kernelsu / ksu / kpatch / apatch 属于管理器本体，绝不能拦。
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=$((fail+1)); fi; }

BLK=$(awk '/只有「别的 SUSFS LKM」才是硬冲突/,/^fi$/' module/load.sh)
ok "存在硬冲突检查" "$(printf '%s' "$BLK" | grep -c 'coexist_force_load')" "3"
ok "排除自身 susfs_guard_lkm" "$(printf '%s' "$BLK" | grep -c "grep -v '^susfs_guard_lkm\$'")" "1"
ok "拒绝时暂停自动加载" "$(printf '%s' "$BLK" | grep -c 'pause_autoload')" "1"
ok "拒绝时直接 fail" "$(printf '%s' "$BLK" | grep -c 'fail "检测到其它 SUSFS LKM')" "1"

# 匹配逻辑：只认 susfs*，且排除我们自己
SIM_SYS_MOD=$(mktemp)
printf "susfs_guard_lkm\nsusfs_lkm_54\nkernelsu\nksu\ngeneric_pid_guard\n" > "$SIM_SYS_MOD"
FOREIGN=$(grep -E '^susfs' "$SIM_SYS_MOD" | grep -v '^susfs_guard_lkm$' | tr '\n' ' ')
ok "识别出别的 SUSFS LKM" "$FOREIGN" "susfs_lkm_54 "

printf "susfs_guard_lkm\nkernelsu\nksu\ngeneric_pid_guard\n" > "$SIM_SYS_MOD"
FOREIGN=$(grep -E '^susfs' "$SIM_SYS_MOD" | grep -v '^susfs_guard_lkm$' | tr '\n' ' ')
ok "只有自己时不误拦" "$FOREIGN" ""

printf "kernelsu\nksu\nkpatch\napatch\n" > "$SIM_SYS_MOD"
FOREIGN=$(grep -E '^susfs' "$SIM_SYS_MOD" | grep -v '^susfs_guard_lkm$' | tr '\n' ' ')
ok "管理器本体不触发拦截" "$FOREIGN" ""
rm -f "$SIM_SYS_MOD"

ok "配置默认值为 0（默认拒绝）" "$(grep -c '^coexist_force_load=0$' module/config/config.ini.default)" "1"
ok "配置项进布尔校验白名单" "$(grep -c 'coexist_force_load)' module/ctl.sh)" "1"

echo
echo "pass=$pass fail=$fail"
[ "$fail" = 0 ] && echo "ALL PASS" || echo "HAS FAILURE"
