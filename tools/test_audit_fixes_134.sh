#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# 2026-12-23 审计修复回归：
# 1) 旧管理器 ksu_susfs 缺 set_sdcard_root_path 时，select_susfs_bin 优先选内置新版 ksu_susfs_good
# 2) apply.sh 完整性闸门 _cf_run 位于快速路径之前
# 3) 符号链接陈旧 inode 检查使用 stat -L，sus_path_loop 豁免 ino=0
# 4) hidden_apps 复用 susfs_path_node_has 且规范化保护用户规则
set -u
REPO="${1:-.}"
[ -f "$REPO/module/module.prop" ] || REPO="$REPO/.."
MOD="$REPO/module"
[ -f "$MOD/module.prop" ] || { echo "FAIL: module dir not found: $1"; exit 1; }

fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }

TMP=$(mktemp -d)
mkdir -p "$TMP/bin" "$TMP/state"

# 1) select_susfs_bin: 旧管理器 CLI vs 新版内置 universal binary
OLD_BIN="$TMP/old_ksu_susfs"
NEW_BIN="$TMP/bin/ksu_susfs_good"
MOD_BIN="$TMP/modern_ksu_susfs"

cat > "$OLD_BIN" <<'EOF'
#!/bin/sh
case "$1" in
    show) echo "v2.4.0"; exit 0 ;;
    *) echo "usage: ksu_susfs <CMD>"; echo "  add_sus_path </path>"; exit 1 ;;
esac
EOF
cat > "$NEW_BIN" <<'EOF'
#!/bin/sh
case "$1" in
    show) echo "v2.4.0"; exit 0 ;;
    *) echo "usage: ksu_susfs <CMD>"; echo "  set_sdcard_root_path </path>"; exit 1 ;;
esac
EOF
cp "$NEW_BIN" "$MOD_BIN"
chmod +x "$OLD_BIN" "$NEW_BIN" "$MOD_BIN"

got1=$(MODDIR="$TMP" STATE="$TMP/state" sh -c '
. "'"$MOD"'/common.sh" >/dev/null 2>&1
_susfs_detect() { _SUSFS_KIND=lkm; }
find_susfs_bin() { echo "'"$OLD_BIN"'"; }
select_susfs_bin
')
chk "旧管理器 ksu_susfs 自动切到内置新版 ksu_susfs_good" "$got1" "$NEW_BIN"

got2=$(MODDIR="$TMP" STATE="$TMP/state" sh -c '
. "'"$MOD"'/common.sh" >/dev/null 2>&1
_susfs_detect() { _SUSFS_KIND=lkm; }
find_susfs_bin() { echo "'"$MOD_BIN"'"; }
select_susfs_bin
')
chk "管理器自带已是新版时继续优先使用管理器自带" "$got2" "$MOD_BIN"

# 2) apply.sh: _cf_run 必须在快速路径之前
cf_line=$(grep -n '_cf_run 2>&1' "$MOD/apply.sh" | head -n 1 | cut -d: -f1)
fp_line=$(grep -n '^# 0\. 快速路径' "$MOD/apply.sh" | head -n 1 | cut -d: -f1)
ok_order=0
[ -n "$cf_line" ] && [ -n "$fp_line" ] && [ "$cf_line" -lt "$fp_line" ] && ok_order=1
chk "apply.sh _cf_run 位于快速路径之前" "$ok_order" "1"

# 3) 符号链接 stat -L 与 sus_path_loop ino=0 豁免
chk "sus_path 与 sus_path_loop 均用 stat -L" "$(grep -c 'stat -L -c %i' "$MOD/apply.sh")" "2"
chk "sus_path 与 sus_path_loop 均豁免 ino=0" "$(grep -c '\*" ino=0 "\*)' "$MOD/apply.sh")" "2"

# 4) hidden_apps 复用 susfs_path_node_has
chk "hidden_apps 不再硬编码 /proc/susfs_path grep" "$(awk '/^# 5a2\./,/^# 5b\./' "$MOD/apply.sh" | grep -cE 'grep .*/proc/susfs_path')" "0"
chk "hidden_apps 使用 susfs_path_node_has" "$(awk '/^# 5a2\./,/^# 5b\./' "$MOD/apply.sh" | grep -c 'susfs_path_node_has')" "3"

# 5) customize.sh 预计算 probe map 必须跳过已缓存/已运行 LKM 且带 timeout，并保留新配置/账本
chk "customize.sh 检查已有 probe map 缓存" "$(grep -c '/data/adb/susfs_probe_map' "$MOD/customize.sh")" "1"
chk "customize.sh 区分已运行 LKM（-P 跳过与内置提示）" "$(grep -c '/sys/module/susfs_guard_lkm' "$MOD/customize.sh")" "2"
chk "customize.sh 给 -P 加 timeout" "$(grep -c 'timeout -k 3 15.*susfs_insmod.*-P' "$MOD/customize.sh")" "1"
chk "customize.sh 升级保留 prop_spoof.conf" "$(grep -c 'prop_spoof\.conf' "$MOD/customize.sh")" "1"
chk "customize.sh 升级保留 hidden_apps_paths.txt" "$(grep -c 'hidden_apps_paths\.txt' "$MOD/customize.sh")" "1"

rm -rf "$TMP"
[ "$fail" = 0 ] && echo "ALL PASS"
exit "$fail"
