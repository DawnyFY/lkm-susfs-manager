#!/bin/sh
# Local fixtures only: no device commands or writes to the source tree.
set -u
R=$(cd "$1" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
M="$T/mod"
mkdir -p "$M/config" "$M/state" "$T/bin"
for f in ctl.sh common.sh; do
    sed "s#/data/adb/modules/susfs_allinone#$M#g" "$R/module/$f" > "$M/$f"
done
printf 'fixture-boot
' > "$T/boot"
export PROC_BOOT_ID_FILE="$T/boot"
REAL_BASE64=$(command -v base64)
REAL_TR=$(command -v tr)
REAL_CAT=$(command -v cat)
export REAL_BASE64 REAL_TR REAL_CAT
cat > "$T/bin/base64" <<'EOF'
#!/bin/sh
input=$(cat)
case "${FAULT:-}:$input" in
    first:config-data*|late:late-data*) printf 'cGFy'; exit 9 ;;
esac
printf '%s' "$input" | "$REAL_BASE64" "$@"
EOF
cat > "$T/bin/tr" <<'EOF'
#!/bin/sh
if [ "${FAULT:-}" = filter ]; then printf partial; exit 8; fi
exec "$REAL_TR" "$@"
EOF
cat > "$T/bin/cat" <<'EOF'
#!/bin/sh
case "${FAULT:-}:${1:-}" in
    snapshot-read:*/.get_bundle.*/bundle) printf partial; exit 7 ;;
esac
exec "$REAL_CAT" "$@"
EOF
chmod +x "$T/bin/base64" "$T/bin/tr" "$T/bin/cat"
fail=0
check() {
    if "$@"; then echo "PASS $*"; else echo "FAIL $*"; fail=1; fi
}
clean() {
    test ! -e "$M/state/apply.lock" || return 1
    test -z "$(find "$M/state" -name '.get_bundle.*' -print)"
}
# Exact missing/empty semantics, including an empty config segment.
for kind in missing empty; do
    if [ "$kind" = empty ]; then
        for f in config.ini sus_path.txt sus_path_loop.txt hide_modules.txt skip_hide.txt sus_mount.txt try_umount.txt sus_map.txt; do
            : > "$M/config/$f"
        done
    fi
    sh "$M/ctl.sh" get_bundle > "$T/out" 2> "$T/err"
    check test "$?" = 0
    printf 'config:
sus_path:
sus_path_loop:
hide_modules:
skip_hide:
sus_mount:
try_umount:
sus_map:
' > "$T/expected"
    check cmp -s "$T/expected" "$T/out"
    check clean
done
printf 'config-data' > "$M/config/config.ini"
printf 'late-data' > "$M/config/sus_map.txt"
for fault in first late filter snapshot-read; do
    FAULT="$fault" PATH="$T/bin:$PATH" sh "$M/ctl.sh" get_bundle > "$T/out" 2> "$T/err"
    rc=$?
    echo "fault=$fault rc=$rc stdout_bytes=$(wc -c < "$T/out")"
    check test "$rc" -ne 0
    check test ! -s "$T/out"
    check clean
done
# Real encoder, multiline data and simultaneous readers; no fixture lock override.
printf 'alpha
beta
' > "$M/config/sus_path.txt"
sh "$M/ctl.sh" get_bundle > "$T/a" 2> "$T/ae" &
a=$!
sh "$M/ctl.sh" get_bundle > "$T/b" 2> "$T/be" &
b=$!
wait "$a"; check test "$?" = 0
wait "$b"; check test "$?" = 0
check cmp -s "$T/a" "$T/b"
check test "$(wc -l < "$T/a" | tr -d ' ')" = 8
sed -n 's/^sus_path://p' "$T/a" | "$REAL_BASE64" -d > "$T/decoded"
check cmp -s "$M/config/sus_path.txt" "$T/decoded"
check clean
[ "$fail" = 0 ] && echo 'ALL PASS' || echo 'HAS FAILURE'
exit "$fail"
