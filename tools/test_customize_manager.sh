#!/bin/sh
# 离线测试：customize.sh 的管理器识别与标签（KernelSU / Magisk / APatch / 未知）
set -u
REPO="$1"
ROOT="$REPO"
if [ -f "$REPO/module/module.prop" ]; then REPO="$REPO/module"; fi
TMP=$(mktemp -d)
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }
has() { case "$1" in *"$2"*) echo yes ;; *) echo no ;; esac; }

MOD="$TMP/mod"
mkdir -p "$MOD/lib" "$MOD/bin" "$TMP/fakebin"
printf "id=susfs_allinone\nname=x\nversion=1.2.2\nversionCode=14\ndescription=d\n" > "$MOD/module.prop"
printf 'fake-ko\n' > "$MOD/lib/susfs_guard_lkm-android15-6.6.ko"
: > "$MOD/bin/susfs_insmod"
: > "$MOD/bin/ksu_susfs_good"
cat > "$MOD/kmi.sh" <<'EOF'
select_kmi() { echo android15-6.6; }
guess_kmis() { :; }
list_kmis() { echo android15-6.6; }
EOF
# 伪造 awk（让 /proc/version 解析为空）与 cat（提供 osrelease），避免依赖宿主机内核
printf "#!/bin/sh\nexit 0\n" > "$TMP/fakebin/awk"
printf "#!/bin/sh\necho 6.6.77-android15-8-gtest\n" > "$TMP/fakebin/cat"
chmod +x "$TMP/fakebin/awk" "$TMP/fakebin/cat"

run_case() {
    # $@ = KEY=VALUE...
    env -i PATH="$TMP/fakebin:/usr/bin:/bin" MODPATH="$MOD" ARCH=arm64 SUSFS_TEST_HOOK=1 SUSFS_TEST_INSTALLED="$TMP/no_installed" "$@" \
        sh -c 'ui_print(){ printf "UI:%s\n" "$1"; }; abort(){ printf "ABORT:%s\n" "$1"; exit 7; }; set_perm(){ :; }; set_perm_recursive(){ :; }; . "$0/customize.sh"' "$REPO" 2>&1
}

# 1. KernelSU
out=$(run_case KSU=true KSU_VER=4.3.0); rc=$?
chk "KSU 安装成功" "$rc" "0"
chk "KSU 标签" "$(has "$out" "管理器: 4.3.0")" "yes"

# 2. Magisk
out=$(run_case MAGISK_VER=27.0 MAGISK_VER_CODE=27000); rc=$?
chk "Magisk 安装成功" "$rc" "0"
chk "Magisk 标签" "$(has "$out" "管理器: Magisk 27.0")" "yes"

# 3. APatch（会同时带 MAGISK_VER_CODE=27000，必须优先识别成 APatch）
out=$(run_case APATCH=true APATCH_VER=10672 KERNELPATCH=true MAGISK_VER=27.0 MAGISK_VER_CODE=27000); rc=$?
chk "APatch 安装成功" "$rc" "0"
chk "APatch 标签" "$(has "$out" "管理器: APatch 10672")" "yes"
chk "APatch 不误标成 Magisk" "$(has "$out" "管理器: Magisk")" "no"
chk "APatch 打印未验证提示" "$(has "$out" "APatch 未实机验证")" "yes"

# 4. 未知管理器：必须 abort
out=$(run_case); rc=$?
chk "未知管理器被拒" "$rc" "7"
chk "拒绝信息含 APatch" "$(has "$out" "APatch")" "yes"

# 5. 升级保留旧版本号至 state/last_version（避免升级后日志显示 首次安装 -> 新版本）
OLD_MOD="$TMP/old_installed"
mkdir -p "$OLD_MOD/config" "$OLD_MOD/state"
printf "version=1.3.4\n" > "$OLD_MOD/module.prop"
printf "auto_load=1\n" > "$OLD_MOD/config/config.ini"
printf "token=dummy\n" > "$OLD_MOD/state/server_token"
printf "ack123\n" > "$OLD_MOD/state/crash_ack"
rm -f "$MOD/state/last_version" "$MOD/state/server_token" "$MOD/state/crash_ack"
out=$(env -i PATH="$TMP/fakebin:/usr/bin:/bin" MODPATH="$MOD" ARCH=arm64 SUSFS_TEST_HOOK=1 SUSFS_TEST_INSTALLED="$OLD_MOD" KSU=true KSU_VER=4.3.0 \
    sh -c 'ui_print(){ printf "UI:%s\n" "$1"; }; abort(){ printf "ABORT:%s\n" "$1"; exit 7; }; set_perm(){ :; }; set_perm_recursive(){ :; }; . "$0/customize.sh"' "$REPO" 2>&1); rc=$?
chk "升级安装成功" "$rc" "0"
chk "升级保留旧版本号" "$(cat "$MOD/state/last_version" 2>/dev/null)" "1.3.4"
chk "升级保留 crash_ack" "$(cat "$MOD/state/crash_ack" 2>/dev/null)" "ack123"
chk "升级保留 server_token" "$(cat "$MOD/state/server_token" 2>/dev/null)" "token=dummy"

rm -rf "$TMP"
exit "$fail"
