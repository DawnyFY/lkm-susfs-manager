#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# EACCES 诊断：三个真实开关必须被读出来并给出结论（不是一段泛泛建议）
M=$(mktemp -d)
mkdir -p "$M/state" "$M/config"
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=$((fail+1)); fi; }

MODDIR=$M; STATE=$M/state; CONFIG=$M/config
. ./module/common.sh >/dev/null 2>&1

echo "== 场景1：modules_disabled=1"
printf "1\n" > "$M/md"; printf "[none]\n" > "$M/ld"
OUT=$(INSMOD_MODULES_DISABLED_FILE=$M/md INSMOD_LOCKDOWN_FILE=$M/ld insmod_eacces_diagnose 2>&1)
ok "报出 modules_disabled 值（诊断行）" "$(echo "$OUT" | grep -c '^\[i\] modules_disabled=1$')" "1"
ok "给出不可行结论" "$(echo "$OUT" | grep -c "内核已锁定模块加载")" "1"

echo "== 场景2：lockdown=integrity"
printf "0\n" > "$M/md"; printf "[integrity] integrity\n" > "$M/ld"
OUT=$(INSMOD_MODULES_DISABLED_FILE=$M/md INSMOD_LOCKDOWN_FILE=$M/ld insmod_eacces_diagnose 2>&1)
ok "报出 lockdown 值" "$(echo "$OUT" | grep -c "lockdown=\[integrity\]")" "1"
ok "指出需要签名" "$(echo "$OUT" | grep -c "必须用内核信任的证书签名")" "1"

echo "== 场景3：一切正常（无结论输出，但不报错）"
printf "0\n" > "$M/md"; printf "[none]\n" > "$M/ld"
OUT=$(INSMOD_MODULES_DISABLED_FILE=$M/md INSMOD_LOCKDOWN_FILE=$M/ld insmod_eacces_diagnose 2>&1); RC=$?
ok "正常场景返回 0" "$RC" "0"
ok "正常场景不给误报结论" "$(echo "$OUT" | grep -c "内核已锁定\|必须用内核信任")" "0"

echo "== 场景4：errno 13 的说法"
ok "errno_meaning 13 指向 SELinux" "$(errno_meaning 13 | grep -c 'EACCES.*SELinux')" "1"

rm -rf "$M"
echo
echo "pass=$pass fail=$fail"
[ "$fail" = 0 ] && echo "ALL PASS" || echo "HAS FAILURE"
