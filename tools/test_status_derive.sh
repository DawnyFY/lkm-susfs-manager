#!/bin/sh
# 离线回归：status 的 abi_match / effect_verified 必须由证据推导，不能是写死的占位值。
# 这两个字段从 1.2.2 起一直是 abi_match=unknown / effect_verified=not_tested，
# 于是 LKM 已加载成功、符号全部解析通过的机器上，页面照样显示「未验证」。
set -u
REPO="$1"
[ -f "$REPO/module/module.prop" ] && REPO="$REPO/module"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/config" "$T/state"
MODDIR="$T"; CONFIG="$T/config"; STATE="$T/state"
. "$REPO/common.sh"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }

# abi_match：LKM 已加载才是 ok；builtin 没有模块可谈；没加载不猜
chk "lkm 已加载 -> ok"      "$(abi_match_state lkm 1)" "ok"
chk "lkm 未加载 -> unknown" "$(abi_match_state lkm 0)" "unknown"
chk "builtin -> n/a"        "$(abi_match_state builtin 1)" "n/a"
chk "无后端 -> n/a"         "$(abi_match_state none 0)" "n/a"

# effect_verified：只认模块自己报出的效果计数
chk "无后端 -> n/a"                 "$(effect_verified_state none 1 '' '')" "n/a"
chk "pid_guard 已隐藏 -> ok"        "$(effect_verified_state lkm 1 '' '')" "ok"
chk "BL 视图接管 -> ok"             "$(effect_verified_state lkm 0 'enabled=1 cmdline=1' '')" "ok"
chk "属性已改写 -> ok"              "$(effect_verified_state lkm 0 '' 'records=3')" "ok"
chk "没有任何效果证据 -> not_tested" "$(effect_verified_state lkm 0 'enabled=0 cmdline=0' 'records=0')" "not_tested"
chk "参数不可用 -> not_tested"       "$(effect_verified_state lkm 0 unsupported unsupported)" "not_tested"
chk "计数是非数字按 0 处理"          "$(effect_verified_state lkm abc '' '')" "not_tested"

# status 里不能再出现写死的占位值
chk "status 无写死 abi_match" "$(grep -c 'abi_match=unknown' "$REPO/ctl.sh")" "0"
chk "status 无写死 effect_verified" "$(grep -c 'effect_verified=not_tested' "$REPO/ctl.sh")" "0"

[ "$fail" = 0 ] && echo "ALL PASS" || echo "HAS FAILURE"
exit "$fail"
