#!/bin/bash
grep -m5 -iE 'clang version|CLANG_TRIPLE|LLVM=' /tmp/gki-build.log 2>/dev/null
echo "--- llvm dirs"
ls -d /tmp/llvm* /opt/clang* /root/*clang* /usr/lib/llvm-* 2>/dev/null
echo "--- versions"
for c in /tmp/llvm11/bin/clang /usr/lib/llvm-18/bin/clang /usr/bin/clang; do
  if [ -x "$c" ]; then echo -n "$c -> "; "$c" --version 2>/dev/null | head -1; fi
done
