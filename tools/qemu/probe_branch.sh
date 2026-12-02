#!/bin/bash
for b in android16-6.12 android17-6.18 android16-6.12-lts android17-6.18-lts; do
  code=$(curl -s -o /dev/null -w "%{http_code}" -L --max-time 30 -r 0-0 "https://github.com/aosp-mirror/kernel_common/archive/refs/heads/$b.tar.gz")
  echo "$b -> $code"
done
