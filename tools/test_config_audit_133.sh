#!/bin/sh
set -eu
R=$(cd "$1" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
M=$T/mod
mkdir -p "$M/config" "$M/state" "$T/bin"
for f in common.sh ctl.sh; do sed "s#/data/adb/modules/susfs_allinone#$M#g" "$R/module/$f" > "$M/$f"; done
printf 'fixture-boot\n' > "$T/boot_id"
export PROC_BOOT_ID_FILE="$T/boot_id"
MODDIR=$M
. "$M/common.sh"
for state in absent invalid 0 1; do
    for legacy in 0 1; do
        rm -f "$STATE/force_bl_unlocked"
        [ "$state" = absent ] || printf '%s\n' "$state" > "$STATE/force_bl_unlocked"
        printf 'auto_load=1\nforce_bl_unlocked=%s\n' "$legacy" > "$CONFIG/config.ini"
        cfg_purge_reserved
        expected=$legacy
        case "$state" in 0|1) expected=$state ;; esac
        test "$(cat "$STATE/force_bl_unlocked")" = "$expected"
        ! grep -q '^force_bl_unlocked=' "$CONFIG/config.ini"
    done
done
echo 'PASS C1 state absent/invalid/0/1 x legacy 0/1'
printf 'auto_load=1\nforce_bl_unlocked=1\n' > "$CONFIG/config.ini"
printf invalid > "$STATE/force_bl_unlocked"
cp "$CONFIG/config.ini" "$T/original"
( set_force_bl() { return 1; }; if cfg_purge_reserved; then exit 1; fi )
cmp "$CONFIG/config.ini" "$T/original"
echo 'PASS C1 failed persistence retains legacy bytes'
printf 'auto_load=1' > "$CONFIG/config.ini"
printf 'auto_load=0\nanonymous_stats=1\n' > "$CONFIG/config.ini.default"
cfg_ensure_missing_keys >/dev/null
printf 'auto_load=1\nanonymous_stats=1\n' > "$T/expected"
cmp "$CONFIG/config.ini" "$T/expected"
echo 'PASS C4 no-final-LF preserves existing value'
printf 'auto_load=1\nforce_bl_unlocked=0\nanonymous_stats=1\n' > "$CONFIG/config.ini"
printf '1\n' > "$STATE/force_bl_unlocked"
sh "$M/ctl.sh" get_bundle > "$T/bundle"
! grep -q '^force_bl_unlocked=' "$CONFIG/config.ini"
payload=$(cut -d: -f2- "$T/bundle" | paste -sd '|' | base64 | tr -d '\n')
sh "$M/ctl.sh" set_stats 0 > /dev/null
sh "$M/ctl.sh" set_bundle "$payload" > /dev/null
test "$(cfg_get anonymous_stats)" = 0
test "$(cat "$STATE/force_bl_unlocked")" = 1
stale=$(printf 'auto_load=0\nanonymous_stats=1\n' | base64 | tr -d '\n')
sh "$M/ctl.sh" set_config "$stale" >/dev/null
test "$(cfg_get anonymous_stats)" = 0
echo 'PASS C3/C5 real read-save migration and stale bundle/config preserve live stats'
printf '\nreport_install() { :; }\n' >> "$M/common.sh"
sh "$M/ctl.sh" set_stats 1 >/dev/null
test "$(cfg_get anonymous_stats)" = 1
sh "$M/ctl.sh" set_bundle "$payload" >/dev/null
test "$(cfg_get anonymous_stats)" = 1
echo 'PASS C5 dedicated opt-in and opt-out remain functional'
# fork 1 会校验「本机 KMI 确有 fork 包」，原用例依赖宿主 uname -r（WSL 的 6.6.87 匹配不到
# 任何 android KMI）→ 在无设备环境里必然失败。这里把 KMI 选择固定住，测的是写配置逻辑本身。
mkdir -p "$M/lib/fork"
printf 'x' > "$M/lib/fork/susfs_guard_lkm-android15-6.6.ko"
printf 'select_kmi() { printf %%s android15-6.6; }\n' > "$M/kmi.sh"
printf '\nreal_kernel_release() { printf %%s 6.6.77-android15; }\n' >> "$M/common.sh"
sh "$M/ctl.sh" fork 1 >/dev/null
test "$(cfg_get use_fork_lkm)" = 1
test -d "$CONFIG"
sh "$M/ctl.sh" fork 0 >/dev/null
test "$(cfg_get use_fork_lkm)" = 0
echo 'PASS L1 fork switch writes config.ini, not directory'
REAL_CP=$(command -v cp); REAL_MV=$(command -v mv)
export REAL_CP REAL_MV
cat > "$T/bin/cp" <<'EOF'
#!/bin/sh
case "$*" in *'.bundle.old.'*) [ "$FAULT_BACKUP" = 1 ] && exit 8 ;; esac
exec "$REAL_CP" "$@"
EOF
cat > "$T/bin/mv" <<'EOF'
#!/bin/sh
case "$*" in *'.bundle.'*'/sus_path_loop.txt '*) [ "$FAULT_COMMIT" = 1 ] && exit 9 ;; esac
exec "$REAL_MV" "$@"
EOF
chmod +x "$T/bin/cp" "$T/bin/mv"
for f in config.ini sus_path.txt sus_path_loop.txt hide_modules.txt skip_hide.txt sus_mount.txt try_umount.txt sus_map.txt; do
    cp "$CONFIG/$f" "$T/$f.original"
done
for fault in backup commit; do
    FAULT_BACKUP=0 FAULT_COMMIT=0
    [ "$fault" != backup ] || FAULT_BACKUP=1
    [ "$fault" != commit ] || FAULT_COMMIT=1
    export FAULT_BACKUP FAULT_COMMIT
    if PATH="$T/bin:$PATH" sh "$M/ctl.sh" set_bundle "$payload" > "$T/fault.out"; then cat "$T/fault.out"; exit 1; fi
    for f in config.ini sus_path.txt sus_path_loop.txt hide_modules.txt skip_hide.txt sus_mount.txt try_umount.txt sus_map.txt; do
        cmp "$CONFIG/$f" "$T/$f.original"
    done
    if [ "$fault" = commit ]; then
        found=0
        for backup in "$CONFIG"/.bundle.old.*/config.ini; do
            [ -f "$backup" ] || continue
            cmp "$backup" "$T/config.ini.original" && found=1
        done
        test "$found" = 1
    fi
    echo "PASS C2 $fault fault preserves original bytes and recovery material"
done
printf 'kernel_bl_hide=1\n' > "$CONFIG/config.ini"
unset kernel_bl_hide
cfg_load
test "$kernel_bl_hide" = 1
printf 'kernel_bl_hide=0\n' > "$CONFIG/config.ini"
cfg_load
test "$kernel_bl_hide" = 0
echo 'PASS BL fixed-key config import requested-on/default-off'

# set_config owns one EXIT cleanup, including failures after acquiring the lock.
# Simulate the next writer's mkdir-before-pid window after the first release.
sed -i -e 's/^lock_release() {/_real_lock_release() {/' \
    -e 's/^cfg_preserve_stats() {/_real_cfg_preserve_stats() {/' "$M/common.sh"
cat >> "$M/common.sh" <<'HOOK'
lock_release() {
    printf 'release\n' >> "$STATE/release.log"
    _real_lock_release "$@"
    if [ ! -e "$STATE/first_release" ]; then
        : > "$STATE/first_release"
        mkdir "$1"
    fi
}
cfg_preserve_stats() {
    [ "$_CONFIG_FAULT" != stats ] || return 1
    _real_cfg_preserve_stats "$@"
}
mv() {
    if [ "$_CONFIG_FAULT" = commit ] && [ "$2" = "$CONFIG/config.ini.tmp" ]; then
        return 1
    fi
    command mv "$@"
}
HOOK
for mode in success empty invalid_b64 decode validation stats commit; do
    rm -rf "$STATE/apply.lock"
    rm -f "$STATE/release.log" "$STATE/first_release"
    printf 'auto_load=1\nanonymous_stats=0\n' > "$CONFIG/config.ini"
    cp "$CONFIG/config.ini" "$T/before-set-config"
    input=$(printf 'auto_load=0\nanonymous_stats=1\n' | base64 | tr -d '\n')
    case "$mode" in
        empty) input='' ;;
        invalid_b64) input='!' ;;
        decode) input='=' ;;
        validation) input=$(printf 'force_bl_unlocked=1\n' | base64 | tr -d '\n') ;;
    esac
    rc=0
    _CONFIG_FAULT="$mode" sh "$M/ctl.sh" set_config "$input" > "$T/set-config.out" 2>&1 || rc=$?
    if [ "$mode" = success ]; then
        test "$rc" = 0
        grep -qx saved "$T/set-config.out"
        test "$(cfg_get auto_load)" = 0
        test "$(cfg_get anonymous_stats)" = 0
    else
        test "$rc" = 1
        cmp "$CONFIG/config.ini" "$T/before-set-config"
    fi
    test "$(wc -l < "$STATE/release.log" | tr -d ' ')" = 1
    test -d "$STATE/apply.lock"
    test ! -e "$STATE/apply.lock/pid"
    printf 'PASS set_config %s exit=%s release_count=1 successor_unpublished_lock=preserved\n' "$mode" "$rc"
done
# Failed acquisition owns no lock and must never release the existing writer's lock.
printf '\nlock_acquire() { return 1; }\n' >> "$M/common.sh"
rm -f "$STATE/release.log"
printf 'other-writer\n' > "$STATE/apply.lock/pid"
rc=0
_CONFIG_FAULT=acquire sh "$M/ctl.sh" set_config "$input" > "$T/set-config.out" 2>&1 || rc=$?
test "$rc" = 1
test ! -e "$STATE/release.log"
test "$(cat "$STATE/apply.lock/pid")" = other-writer
echo 'PASS set_config acquire failure exit=1 release_count=0 existing_writer_lock=preserved'
