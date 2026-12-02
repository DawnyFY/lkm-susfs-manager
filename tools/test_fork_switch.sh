#!/bin/sh
# 1.3.3 fork 开关：官方 / fork 两套 LKM 的选择与回退
set -u
REPO="$1"
[ -f "$REPO/module/module.prop" ] && REPO="$REPO/module"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }

chk "开关默认关闭" "$(grep -c "^use_fork_lkm=0$" "$REPO/config/config.ini.default")" "1"
chk "白名单已登记" "$(grep -c "use_fork_lkm) use_fork_lkm=" "$REPO/common.sh")" "1"
chk "load.sh 走选择器" "$(grep -c 'KO=$(lkm_pick_ko "$KMI")' "$REPO/load.sh")" "1"
chk "有官方回退分支" "$(grep -c 'KO" = "$KO_FORK"' "$REPO/load.sh")" "1"
chk "ctl.sh 有 fork 子命令" "$(grep -c '^    fork)$' "$REPO/ctl.sh")" "1"

T=$(mktemp -d)
mkdir -p "$T/lib/fork"
echo x > "$T/lib/susfs_guard_lkm-android15-6.6.ko"
echo x > "$T/lib/fork/susfs_guard_lkm-android15-6.6.ko"

pick() {
  MODDIR="$T" use_fork_lkm="$1" sh -c '. "$0/common.sh" >/dev/null 2>&1; lkm_pick_ko android15-6.6' "$REPO"
}

chk "开关 0 选官方" "$(pick 0)" "$T/lib/susfs_guard_lkm-android15-6.6.ko"
chk "开关 1 选 fork" "$(pick 1)" "$T/lib/fork/susfs_guard_lkm-android15-6.6.ko"

# fork 文件缺失时必须回到官方
rm -f "$T/lib/fork/susfs_guard_lkm-android15-6.6.ko"
chk "fork 缺失回落官方" "$(pick 1)" "$T/lib/susfs_guard_lkm-android15-6.6.ko"

rm -rf "$T"
[ "$fail" = 0 ] && echo "ALL PASS" || echo "HAS FAILURE"
exit "$fail"