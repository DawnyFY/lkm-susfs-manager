#!/bin/sh
# 1.3.3：保留键 force_bl_unlocked 不得出现在 config.ini（否则 WebUI 保存被拒）
set -u
REPO="$1"
[ -f "$REPO/module/module.prop" ] && REPO="$REPO/module"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }

chk "默认模板不含保留键" "$(grep -c '^force_bl_unlocked=' "$REPO/config/config.ini.default" || true)" "0"
chk "有清理函数" "$(grep -c '^cfg_purge_reserved()' "$REPO/common.sh")" "1"
chk "apply 调用清理" "$(grep -c '^cfg_purge_reserved locked' "$REPO/apply.sh")" "1"
chk "set_bundle 仍拒绝该键" "$(grep -c 'force_bl_unlocked)' "$REPO/ctl.sh")" "2"

# 行为：旧配置里的该键要被迁到 state 并删除
T=$(mktemp -d)
mkdir -p "$T/config" "$T/state"
printf 'auto_load=1\nforce_bl_unlocked=1\nhide_sus_mnts=1\n' > "$T/config/config.ini"
MODDIR="$T" CONFIG="$T/config" STATE="$T/state" sh -c '. "$0/common.sh" >/dev/null 2>&1; cfg_purge_reserved' "$REPO" >/dev/null 2>&1
chk "config.ini 已删该键" "$(grep -c '^force_bl_unlocked=' "$T/config/config.ini" || true)" "0"
chk "值迁到 state" "$(cat "$T/state/force_bl_unlocked" 2>/dev/null)" "1"
chk "其他键未被破坏" "$(grep -c '^auto_load=1$' "$T/config/config.ini")" "1"

rm -rf "$T"
[ "$fail" = 0 ] && echo "ALL PASS" || echo "HAS FAILURE"
exit "$fail"
