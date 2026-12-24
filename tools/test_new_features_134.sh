#!/bin/sh
# 1.3.4-dev 新功能结构检查：priority_uid_filter / hidden_apps / 应用选择器
set -u
REPO="${1:-.}"
[ -f "$REPO/module/module.prop" ] || REPO="$REPO/.."
ROOT="$REPO"
[ -f "$REPO/module/module.prop" ] || { echo "FAIL: repo root not found: $1"; exit 1; }
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }
chk "config default has priority_uid_filter" "$(grep -c '^priority_uid_filter=' "$ROOT/module/config/config.ini.default")" "1"
chk "config default has hidden_apps" "$(grep -c '^hidden_apps=' "$ROOT/module/config/config.ini.default")" "1"
chk "cfg_load reads priority_uid_filter" "$(grep -c 'priority_uid_filter) priority_uid_filter=' "$ROOT/module/common.sh")" "1"
chk "cfg_load reads hidden_apps" "$(grep -c 'hidden_apps) hidden_apps=' "$ROOT/module/common.sh")" "1"
chk "apply calls priority filter" "$(grep -c 'apply_priority_uid_filter ||' "$ROOT/module/apply.sh")" "1"
chk "hidden_apps hides both FUSE and raw paths" "$(grep -c '/sdcard/Android/data /sdcard/Android/obb /sdcard/Android/media /data/media/0/Android/data' "$ROOT/module/apply.sh")" "1"
chk "hidden_apps temp file uses pid" "$(grep -c 'hidden_apps_paths.txt.new.\$\$' "$ROOT/module/apply.sh")" "1"
chk "ini default empty for hidden_apps" "$(grep -c '\"hidden_apps\"\].includes(key)' "$ROOT/webui/src/ini.ts")" "1"
chk "AppPicker has system toggle" "$(grep -c 'showSystem' "$ROOT/webui/src/components/AppPicker.vue")" "4"
exit "$fail"
