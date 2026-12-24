#!/bin/sh
# 回归：sus_path 路径验证需接受尾斜杠与符号链接别名（1.3.4 日志修复）
set -u
REPO="$1"
if [ -f "$REPO/module/module.prop" ]; then REPO="$REPO/module"; fi
TMP=$(mktemp -d)
mkdir -p "$TMP/target" "$TMP/state"
ln -s target "$TMP/link"
NODE="$TMP/susfs_path"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }
FAKEBIN="$TMP/fake_ksu"
printf '#!/bin/sh\nexit 0\n' > "$FAKEBIN"
chmod +x "$FAKEBIN" 2>/dev/null || true
printf 'path=%s/target dev=1 ino=1 name=target\n' "$TMP" > "$NODE"

out1=$(MODDIR="$TMP" STATE="$TMP/state" SUSFS_PATH_NODE="$NODE" BIN="$FAKEBIN" sh -c '
. "'"$REPO"'/common.sh" >/dev/null 2>&1
susfs_path_add "'"$TMP"'/link" && echo OK || echo FAIL
' 2>&1 | tail -1)
chk "符号链接别名识别为已注册" "$out1" "OK"

out2=$(MODDIR="$TMP" STATE="$TMP/state" SUSFS_PATH_NODE="$NODE" BIN="$FAKEBIN" sh -c '
. "'"$REPO"'/common.sh" >/dev/null 2>&1
susfs_path_add "'"$TMP"'/target/" && echo OK || echo FAIL
' 2>&1 | tail -1)
chk "尾斜杠路径识别为已注册" "$out2" "OK"

: > "$NODE"
out3=$(MODDIR="$TMP" STATE="$TMP/state" SUSFS_PATH_NODE="$NODE" BIN="" sh -c '
. "'"$REPO"'/common.sh" >/dev/null 2>&1
susfs_path_add "'"$TMP"'/target/" && echo OK || echo FAIL
' 2>&1 | tail -1)
chk "节点回退写入去尾斜杠路径" "$out3" "OK"
chk "节点写入行不带尾斜杠" "$(grep -c "^add $TMP/target$" "$NODE")" "1"
# 存储别名：已有 /sdcard 规则时 /storage/emulated/0 视为同一目录
: > "$NODE"
printf 'path=/sdcard/Documents dev=1 ino=2 name=Documents\n' > "$NODE"
out4=$(MODDIR="$TMP" STATE="$TMP/state" SUSFS_PATH_NODE="$NODE" BIN="$FAKEBIN" sh -c '
. "'"$REPO"'/common.sh" >/dev/null 2>&1
susfs_path_add /storage/emulated/0/Documents && echo OK || echo FAIL
' 2>&1 | tail -1)
chk "存储别名识别为已注册" "$out4" "OK"

# CLI 拒绝（重复 inode）但别名规则已存在时，节点写失败也应视为成功
: > "$NODE"
printf 'path=/sdcard/Documents dev=1 ino=2 name=Documents\n' > "$NODE"
REJECTBIN="$TMP/reject_ksu"
printf '#!/bin/sh\nexit 1\n' > "$REJECTBIN"
chmod +x "$REJECTBIN" 2>/dev/null || true
chmod 444 "$NODE" 2>/dev/null || true
out5=$(MODDIR="$TMP" STATE="$TMP/state" SUSFS_PATH_NODE="$NODE" BIN="$REJECTBIN" sh -c '
. "'"$REPO"'/common.sh" >/dev/null 2>&1
susfs_path_add /storage/emulated/0/Documents && echo OK || echo FAIL
' 2>&1 | tail -1)
chk "节点写失败但别名已存在算成功" "$out5" "OK"
chmod 644 "$NODE" 2>/dev/null || true
rm -rf "$TMP"
exit "$fail"
