#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# 模块 Action：手动加载并应用，不依赖开机自动加载。
# 兼容 KernelSU 官方版及 SukiSU / ReSukiSU / KernelSU Next 等分支。
MODDIR=/data/adb/modules/susfs_allinone
. "$MODDIR/common.sh"

echo "***************************************"
echo " SUSFS 管理器"
echo "***************************************"
echo "[i] 管理器: $(ksu_branch)"

sh "$MODDIR/load.sh" manual
load_rc=$?
if [ "$load_rc" = "0" ] || susfs_kernel_ready; then
    sh "$MODDIR/apply.sh"
    rc=$?
else
    rc=$load_rc
fi

BIN=$(select_susfs_bin)
# 只有 apply 真正成功才算完成：apply 可能因锁忙/文件被改/loading 残留而跳过，
# 这种情况下 LKM 虽然就绪，规则并没有下发，不能报成功、更不能清掉启动守卫。
if { [ "$rc" = "0" ] || [ "$rc" = "5" ]; } && susfs_kernel_ready; then
    echo "[OK] SUSFS 已就绪（$(susfs_kernel_kind)）"
    [ -n "$BIN" ] && "$BIN" show version
    printf "[i] 用户 sus_path 规则: "
    grep '^path=' /proc/susfs_path 2>/dev/null | grep -v '\[ours:' | sed 's/^path=//' | awk '{print $1}' | sort -u | wc -l
    printf "[i] kernelsu 隐藏: "
    if grep -qw -- kernelsu /proc/susfs_hide_modules 2>/dev/null; then echo "是"; else echo "否"; fi
    echo "[i] ksu_susfs: ${BIN:-无}"
    echo "[i] 日志: $MODDIR/apply.log"
    _af=$(cat "$MODDIR/state/apply_fails" 2>/dev/null)
    case "$_af" in ''|*[!0-9]*) _af=0 ;; esac
    [ "$_af" -gt 0 ] && echo "[!] 注意：本次有 $_af 条规则下发失败，详见 apply.log"
    clear_boot_guard
    echo "[i] 完成，不需要重启。"
else
    echo "[!] 应用未完成（load rc=$load_rc, apply rc=$rc），规则可能没有全部下发"
    echo "----- apply.log 最后 20 行 -----"
    tail -n 20 "$MODDIR/apply.log" 2>/dev/null
    echo "----- load.log 最后 20 行 -----"
    tail -n 20 "$MODDIR/load.log" 2>/dev/null
fi
