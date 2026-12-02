#!/bin/bash
set -u
clone() {
  B=$1; D=$2
  rm -rf "$D"
  echo "=== start $B -> $D @ $(date +%T)"
  GIT_HTTP_MAX_REQUEST_BUFFER=100M git -c http.postBuffer=524288000 -c core.compression=0 \
    clone --depth 1 --single-branch -b "$B" --progress \
    https://github.com/aosp-mirror/kernel_common.git "$D" > "$D.log" 2>&1
  echo "  rc=$? $(date +%T) size=$(du -sh "$D" 2>/dev/null | cut -f1)"
}
clone android16-6.12 /tmp/src612new &
P1=$!
clone android17-6.18 /tmp/src618new &
P2=$!
wait $P1; wait $P2
echo "=== done"
ls -d /tmp/src612new /tmp/src618new 2>/dev/null
