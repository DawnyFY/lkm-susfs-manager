#!/bin/sh
set -eu
R=$(cd "$1" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
MODDIR=$T CONFIG=$T/config STATE=$T/state
mkdir -p "$CONFIG" "$STATE"
sed "s#/sys/module/susfs_guard_lkm/parameters/kernel_bl_hide#$T/param#g" "$R/module/common.sh" > "$T/common.sh"
. "$T/common.sh"
cp "$R/module/config/config.ini.default" "$CONFIG/config.ini"
cfg_load
test "$kernel_bl_hide" = 0
apply_kernel_bl_hide > /dev/null
printf 'kernel_bl_hide=1\n' > "$CONFIG/config.ini"
cfg_load
test "$kernel_bl_hide" = 1
if apply_kernel_bl_hide > /dev/null; then echo 'FAIL unsupported enable'; exit 1; fi
printf '0\n' > "$T/param"
apply_kernel_bl_hide > /dev/null
test "$(cat "$T/param")" = 1
kernel_bl_hide=0
apply_kernel_bl_hide > /dev/null
test "$(cat "$T/param")" = 0
kernel_bl_hide=invalid
if apply_kernel_bl_hide > /dev/null; then echo 'FAIL invalid value'; exit 1; fi
test "$(cat "$T/param")" = 0
kernel_bl_hide=1
cat() { printf '0\n'; }
if apply_kernel_bl_hide > /dev/null; then echo 'FAIL readback mismatch'; exit 1; fi
unset -f cat
rm "$T/param"; mkdir "$T/param"
if apply_kernel_bl_hide > /dev/null; then echo 'FAIL write error'; exit 1; fi
echo 'PASS: BL apply unsupported/off/on/restore/invalid/readback/write-failure'
