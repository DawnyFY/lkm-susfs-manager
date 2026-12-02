#!/bin/bash
# 立刻停掉所有基线构建进程（断电前干净收尾，避免 WSL 磁盘非正常掉电）。
pkill -TERM -f baseline_all.sh 2>/dev/null
pkill -TERM -f baseline_recipe.sh 2>/dev/null
sleep 2
pkill -TERM -f "make -C /mnt/d/kernel-src" 2>/dev/null
sleep 3
pkill -KILL -f "make -C /mnt/d/kernel-src" 2>/dev/null
pkill -KILL -f baseline_all.sh 2>/dev/null
pkill -KILL -f baseline_recipe.sh 2>/dev/null
sleep 1
echo "剩余 make 进程: $(ps -ef | grep -c '[m]ake')"
echo "剩余构建脚本: $(ps -ef | grep -c '[b]aseline_')"
sync
