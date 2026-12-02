#!/bin/bash
T=codeload.github.com/aosp-mirror/kernel_common/tar.gz/refs/heads/android16-6.12
for M in "https://ghfast.top/https://$T" "https://gh-proxy.com/https://$T" "https://ghproxy.net/https://$T" "https://hub.gitmirror.com/https://$T" "https://cdn.jsdelivr.net/gh/aosp-mirror/kernel_common@android16-6.12/README"; do
  out=$(curl -s -o /dev/null -D - --max-time 25 -r 0-1023 -L "$M" 2>/dev/null | grep -iE "^HTTP/|content-range" | tr -d "\r" | tr "\n" " ")
  echo "$M -> $out"
done
