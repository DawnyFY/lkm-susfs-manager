#!/bin/bash
# 修正 read 的重定向顺序：POSIX sh 按从左到右处理重定向，
# "read -r X < file 2>/dev/null" 在 file 不存在时仍会把 shell 的诊断打到 stderr；
# 把 2>/dev/null 放到 < 前面才能真正静默。
set -uo pipefail
cd /mnt/d/aimod/ksu-audit/release-repo || exit 1
n=0
for f in module/*.sh; do
  before=$(grep -cE "read -r [^<]*< .*2>/dev/null" "$f" || true)
  [ "$before" = "0" ] && continue
  sed -i -E 's/^([[:space:]]*read -r [^<]*)< ([^ ]+) 2>\/dev\/null$/\1 2>\/dev\/null < \2/' "$f"
  after=$(grep -cE "read -r [^<]*< .*2>/dev/null" "$f" || true)
  printf "%-22s 修正 %s 处，剩余 %s\n" "$(basename "$f")" "$before" "$after"
  n=$((n + before - after))
done
echo "合计修正 $n 处"
echo "=== 语法检查"
for f in module/*.sh; do sh -n "$f" || echo "SYNTAX FAIL $f"; done
echo "OK"
