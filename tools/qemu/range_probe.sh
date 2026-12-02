#!/bin/bash
U=https://codeload.github.com/aosp-mirror/kernel_common/tar.gz/refs/heads/android16-6.12
echo "== range probe"
curl -s -D - -o /dev/null --max-time 30 -r 0-1023 "$U" | grep -iE "HTTP/|content-range|content-length" | head -5
echo "== head size"
curl -sI -L --max-time 30 "$U" | grep -iE "HTTP/|content-length" | head -4
