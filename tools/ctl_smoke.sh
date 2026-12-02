#!/bin/bash
set -u
R=/mnt/d/aimod/ksu-audit/release-repo/module
M=/data/adb/modules/susfs_allinone
bash -n "$R/ctl.sh" && echo "syntax OK"
cp -a "$R"/ctl.sh "$M"/ctl.sh
echo "=== bundle"; sh "$M/ctl.sh" prop_spoof_bundle
echo "=== set via base64"
B=$(printf "verifiedbootstate = green\nflash.locked = 1\nmanufacturer = nubia\n" | base64 -w0)
sh "$M/ctl.sh" prop_targets_set "$B"
echo "--- file:"; cat "$M/config/prop_spoof.conf"
echo "=== invalid key via base64"
B2=$(printf "evil.key = 1\n" | base64 -w0)
sh "$M/ctl.sh" prop_targets_set "$B2"; echo "rc=$?"
echo "=== stdin path still works"
printf "verifiedbootstate = green\n" | sh "$M/ctl.sh" prop_targets_set
