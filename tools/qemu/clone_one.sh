#!/bin/bash
set -u
B=$1; D=$2
rm -rf "$D" "$D.log"
echo "=== $B @ $(date +%T)"
git -c http.version=HTTP/1.1 -c http.postBuffer=104857600 -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=120 \
  clone --depth 1 --single-branch -b "$B" --progress \
  https://github.com/aosp-mirror/kernel_common.git "$D" > "$D.log" 2>&1
rc=$?
echo "rc=$rc @ $(date +%T) size=$(du -sh "$D" 2>/dev/null | cut -f1)"
[ $rc -ne 0 ] && tail -c 300 "$D.log" | tr "\r" "\n" | tail -3
