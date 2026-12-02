#!/bin/bash
# 丢弃某个 KMI 的输出目录（用于清掉混入错误工具链的脏对象），并停掉它正在跑的构建。
set -uo pipefail
KMI=${1:?KMI}
BASE=${BASE:-/root/kb/base}
echo "killing builders for $KMI"
pkill -TERM -f "baseline_recipe.sh $KMI " 2>/dev/null
pkill -TERM -f "kernel-src/$KMI-src" 2>/dev/null
sleep 3
pkill -KILL -f "kernel-src/$KMI-src" 2>/dev/null
sleep 1
rm -rf "$BASE/$KMI"
echo "removed $BASE/$KMI: $([ -d "$BASE/$KMI" ] && echo NO || echo yes)"
