#!/bin/sh
# 离线测试：1.3.5 LSPosed v2.x 兼容性修复（fork LKM held_fd_bypass + compat_check/doctor）
set -u
REPO="${1:-.}"
MOD="$REPO"
[ -f "$REPO/module/module.prop" ] && MOD="$REPO/module"
ROOT=$(dirname "$MOD")
[ -d "$ROOT/source/upstream-lkm" ] || ROOT="$REPO"

fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }

SP="$ROOT/source/upstream-lkm/kernel/sus_path.c"
PATCH="$ROOT/source/upstream-lkm/patches/0005-sus-path-held-fd-bypass.patch"

chk "sus_path.c 定义 0440 held_fd_bypass 参数" "$(grep -c 'module_param(held_fd_bypass, int, 0440);' "$SP")" "1"
chk "sus_path.c 含 sus_path_caller_holds_inode" "$(grep -c '^static bool sus_path_caller_holds_inode(' "$SP")" "1"
chk "sus_path.c 仅对普通文件 S_ISREG 放行" "$(grep -c 'S_ISREG(inode->i_mode)' "$SP")" "1"
chk "sus_path.c 仍拒绝显式隐藏的目标 inode" "$(awk '/^static bool sus_path_caller_holds_inode\(/{f=1} f{print} f && /^}/{exit}' "$SP" | grep -c 'if (sus_path_inode_hidden(inode))')" "1"
chk "sus_path.c 使用 RCU files_fdtable 无锁检查已持有 FD 并防 PF_KTHREAD" "$(awk '/^static bool sus_path_caller_holds_inode\(/{f=1} f{print} f && /^}/{exit}' "$SP" | grep -c 'files_fdtable(files)\|PF_KTHREAD\|rcu_read_lock')" "3"
chk "vfs_open 与 lookup 均接入 held_fd_bypass" "$(grep -c '!sus_path_caller_holds_inode(ctx->inode)' "$SP")" "2"
chk "存在补丁 0005-sus-path-held-fd-bypass.patch" "$([ -s "$PATCH" ] && echo yes || echo no)" "yes"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/cfg" "$TMP/mods/zygisksu" "$TMP/mods/zygisk_lsposed" "$TMP/neo"
printf '/data/adb\n' > "$TMP/cfg/sus_path.txt"
printf 'replace_rules=0\nauto_try_umount=0\n' > "$TMP/cfg/config.ini"

run_compat() {
    sh -c '
        MODDIR="$1"; CONFIG="$2"; STATE="$2"
        . "$MODDIR/common.sh"
        compat_check
    ' _ "$MOD" "$TMP/cfg"
}

# 1. Zygisk Next 启用 + 残留 /data/adb/neozygisk + 未启用 held_fd_bypass
out1=$(COMPAT_MODULES_DIR="$TMP/mods" COMPAT_NEOZYGISK_DIR="$TMP/neo" \
    COMPAT_HELD_FD_PARAM="$TMP/no_such_param" run_compat)
chk "zygisksu+残留目录 不再误报 NeoZygisk 崩溃" "$(printf '%s' "$out1" | grep -c '检测到 NeoZygisk 且 sus_path')" "0"
chk "zygisksu+残留目录 输出残留备注" "$(printf '%s' "$out1" | grep -c '残留目录')" "1"
chk "LSPosed+无 held_fd_bypass 给出修复建议" "$(printf '%s' "$out1" | grep -c 'held_fd_bypass\|关闭「卸载模块」')" "1"

# 2. LSPosed + held_fd_bypass=1
printf '1\n' > "$TMP/held_fd_bypass"
out2=$(COMPAT_MODULES_DIR="$TMP/mods" COMPAT_NEOZYGISK_DIR="$TMP/neo" \
    COMPAT_HELD_FD_PARAM="$TMP/held_fd_bypass" run_compat)
chk "LSPosed+held_fd_bypass=1 确认已兼容" "$(printf '%s' "$out2" | grep -c '已启用 held_fd_bypass')" "1"
chk "LSPosed+held_fd_bypass=1 不再报闪退告警" "$(printf '%s' "$out2" | grep -c '可能闪退')" "0"

# 3. 真实 NeoZygisk 模块存在（无 disable）时仍告警
mkdir -p "$TMP/mods2/neozygisk"
out3=$(COMPAT_MODULES_DIR="$TMP/mods2" COMPAT_NEOZYGISK_DIR="$TMP/no_neo" \
    COMPAT_HELD_FD_PARAM="$TMP/no_such_param" run_compat)
chk "真实 NeoZygisk 启用时仍告警" "$(printf '%s' "$out3" | grep -c '检测到 NeoZygisk 且 sus_path')" "1"

exit "$fail"
