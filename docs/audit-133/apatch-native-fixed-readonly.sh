lkm_present() {
    [ -e /proc/susfs_path ] || [ -d /sys/module/susfs_guard_lkm ] || [ -d /sys/module/susfs ]
}
_susfs_detect() {
    [ -n "${_SUSFS_KIND:-}" ] && return 0
    if lkm_present; then
        _SUSFS_KIND=lkm
        return 0
    fi
    for _sd_b in "$(find_susfs_bin 2>/dev/null)" "$(find_susfs_backup 2>/dev/null)"; do
        [ -n "$_sd_b" ] && [ -x "$_sd_b" ] || continue
        # Native prctl backends need no fork proc nodes. Validate the handshake, not exit=0.
        _sd_ver=$("$_sd_b" show version 2>/dev/null) || continue
        printf '%s\n' "$_sd_ver" | grep -Eq '^v?[0-9]+\.[0-9]+\.[0-9]+([-.+_][A-Za-z0-9._+-]+)?$' || continue
        _sd_v=$("$_sd_b" show variant 2>/dev/null) || _sd_v=""
        _sd_f=$("$_sd_b" show enabled_features 2>/dev/null) || _sd_f=""
        case "$_sd_v" in GKI|NON-GKI|NON_GKI) ;;
            *) printf '%s\n' "$_sd_f" | grep -Eq '^CONFIG_KSU_SUSFS_[A-Z0-9_]+(=y)?$' || continue ;;
        esac
        _SUSFS_KIND=builtin
        return 0
    done
    _SUSFS_KIND=none
}
susfs_kernel_kind() {
    _susfs_detect
    printf '%s' "$_SUSFS_KIND"
}
susfs_kernel_ready() {
    _susfs_detect
    [ "$_SUSFS_KIND" != "none" ]
}
find_susfs_bin() { printf "%s\n" /data/adb/ksu/bin/ksu_susfs; }
find_susfs_backup() { return 1; }
_SUSFS_KIND=
_susfs_detect
printf "backend=%s\n" "$_SUSFS_KIND"
if susfs_kernel_ready; then echo ready=1; else echo ready=0; exit 1; fi
test "$_SUSFS_KIND" = builtin
