#!/bin/sh
set -eu
R=$(cd "$1" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
M=$T/mod
mkdir -p "$M/config" "$M/state" "$M/bin" "$M/lib/fork" "$T/bin"
printf 'fixture-boot\n' > "$T/boot_id"
export PROC_BOOT_ID_FILE="$T/boot_id"
for f in common.sh ctl.sh load.sh; do
    sed -e "s#/data/adb/modules/susfs_allinone#$M#g" -e "s#/proc/sys/kernel/random/boot_id#$T/boot_id#g" "$R/module/$f" > "$M/$f"
done
printf 'use_fork_lkm=1\nload_retry_max=8\n' > "$M/config/config.ini"
echo ko > "$M/lib/susfs_guard_lkm-test.ko"
echo ko > "$M/lib/fork/susfs_guard_lkm-test.ko"
printf 'select_kmi() { echo test; }\n' > "$M/kmi.sh"
cat >> "$M/common.sh" <<'EOF'
_cf_gate() { return 0; }
_cf_run() { return 0; }
root_family() { echo fixture; }
save_real_uname() { :; }
pstore_crash_suspect() { return 1; }
pstore_crash_foreign() { :; }
kernelpatch_present() { return 1; }
ensure_susfs_bin() { echo "$MODDIR/bin/query"; }
select_susfs_bin() { echo "$MODDIR/bin/query"; }
susfs_bin_runnable() { return 0; }
find_susfs_bin() { :; }
find_susfs_backup() { :; }
lkm_present() { [ -f "$STATE/backend" ]; }
susfs_node_ready() { [ -f "$STATE/backend" ]; }
autoload_paused() { return 1; }
apply_hide_modules() { [ -f "$STATE/loading" ] || return 1; }
restore_config_if_missing() { :; }
real_kernel_release() { echo 6.6.1-test; }
kernel_release_spoofed() { return 1; }
kernel_load_preflight() { return 0; }
lkm_symbols_check() { :; }
getprop() { echo 0; }
diag_load_failure() { :; }
clear_boot_guard_keep_pause() { :; }
EOF
cat > "$M/bin/query" <<'EOF'
#!/bin/sh
case "$2" in version) echo v2.3.0 ;; variant) echo GKI ;; enabled_features) echo CONFIG_KSU_SUSFS_SUS_PATH ;; esac
EOF
cat > "$M/bin/susfs_insmod" <<'EOF'
#!/bin/sh
M=$(dirname "$(dirname "$0")")
S=$M/state
[ -f "$S/loading" ] || { echo missing-marker >> "$S/calls"; exit 99; }
MOD=
for a in "$@"; do
  case "$a" in -*) ;; *) MOD=$a; break ;; esac
done
[ -n "$MOD" ] || MOD=$1
printf '%s marker=yes attempts=%s\n' "$MOD" "$(cat "$S/load_attempts")" >> "$S/calls"
mode=$(cat "$S/mode")
case "$mode" in
 fallback) case "$MOD" in */fork/*) exit 1 ;; esac ;;
 timeout) touch "$S/backend"; exit 124 ;;
 eexist) touch "$S/backend"; echo 'errno 17 EEXIST'; exit 1 ;;
esac
touch "$S/backend"
exit 0
EOF
chmod +x "$M/bin/query" "$M/bin/susfs_insmod"
for mode in paused loaded locked native; do
    rm -f "$M/state/backend" "$M/state/autoload_paused" "$M/state/load_attempts" "$M/state/calls" "$M/disable"
    case "$mode" in
        paused) touch "$M/state/autoload_paused" ;;
        loaded) touch "$M/state/backend" ;;
        native) cp "$M/common.sh" "$T/common.save"; printf '\nfind_susfs_bin() { echo "$MODDIR/bin/query"; }\nkernelpatch_present() { return 0; }\n' >> "$M/common.sh" ;;
        locked) cp "$M/common.sh" "$T/common.save"; printf '\nlock_acquire() { return 1; }\n' >> "$M/common.sh" ;;
    esac
    for n in 1 2 3; do sh "$M/load.sh" auto || [ "$mode" = locked ]; done
    test ! -e "$M/state/load_attempts"
    test ! -e "$M/disable"
    test ! -e "$M/state/calls"
    case "$mode" in locked|native) cp "$T/common.save" "$M/common.sh" ;; esac
    echo "PASS L2 three $mode no-op calls do not count insertions"
done
for mode in success fallback timeout eexist; do
    rm -f "$M/state/backend" "$M/state/autoload_paused" "$M/state/load_attempts" "$M/state/calls" "$M/disable"
    echo "$mode" > "$M/state/mode"
    sh "$M/load.sh" manual
    test -e "$M/state/backend"
    test ! -e "$M/state/loading"
    test ! -e "$M/state/load_attempts"
    count=1; source=fork
    [ "$mode" != fallback ] || { count=2; source=official; }
    case "$mode" in timeout|eexist) source=unknown ;; esac
    test "$(wc -l < "$M/state/calls" | tr -d ' ')" = "$count"
    test "$(grep -c 'marker=yes' "$M/state/calls")" = "$count"
    test "$(cat "$M/state/lkm_source")" = "$source"
    grep -q 'attempts=1$' "$M/state/calls"
    # 单次加载内的 fork->official 回退只计 1 次尝试，避免一次用完 load_retry_max=2 自禁用模块
    test "$(grep -c 'attempts=1$' "$M/state/calls")" = "$count"
    # Exercise the exact status source fields without unrelated host capability probes.
    awk '/^    _requested=official/,/^    printf '\''lkm_present/ { if ($0 !~ /printf '\''lkm_present/) print }' "$M/ctl.sh" > "$T/source.sh"
    actual=$(MODDIR="$M" STATE="$M/state" SUSFS_KIND=lkm use_fork_lkm=1 sh "$T/source.sh")
    printf '%s\n' "$actual" | grep -qx "lkm_source=$source"
    printf '%s\n' "$actual" | grep -qx 'lkm_source_requested=fork'
    echo "PASS L3/L4/L5 $mode calls=$count actual=$source requested=fork marker complete"
done
# Native-only BL parameters are not sufficient evidence of a loaded LKM.
mkdir -p "$T/native/sys/module/kernelsu/parameters" "$T/native/proc"
echo 1 > "$T/native/sys/module/kernelsu/parameters/kernel_bl_hide"
awk '/^lkm_present\(\)/,/^}/' "$R/module/common.sh" | sed -e "s#/sys/#$T/native/sys/#g" -e "s#/proc/#$T/native/proc/#g" > "$T/native.sh"
if sh -c '. "$1"; lkm_present' sh "$T/native.sh"; then echo 'FAIL native params count as LKM'; exit 1; fi
echo 'PASS native-only parameters do not establish LKM readiness'
