#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
echo "=== 备份我们构建的产物（留档）"
mkdir -p /tmp/our-builds-archive && cp -f $REPO/module/lib/fork/*.ko /tmp/our-builds-archive/ 2>/dev/null
ls /tmp/our-builds-archive | wc -l
echo "=== 用 11-30 已验证产物覆盖 lib/fork"
cp -f /tmp/uifix/lib/fork/*.ko $REPO/module/lib/fork/
ls -l $REPO/module/lib/fork/*.ko | awk '{print $5, $9}'
echo "=== 校验 6.6 哈希"
sha256sum $REPO/module/lib/fork/susfs_guard_lkm-android15-6.6.ko | cut -c1-24
echo "=== 重新打包"
cd $REPO && python3 tools/build_module_zip.py 2>&1 | tail -3
python3 tools/check_zip.py 2>&1 | tail -3
