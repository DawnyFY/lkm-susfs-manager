#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
echo "对照构建：从层表里摘掉 spoof_prop（保留源文件，不参与层循环）"
cp -f $REPO/source/upstream-lkm/kernel/susfs_main.c /tmp/susfs_main.c.full
python3 - <<PY
import re,pathlib
p=pathlib.Path("$REPO/source/upstream-lkm/kernel/susfs_main.c")
s=p.read_text()
s=s.replace("    SUSFS_L_SPOOF_PROP,\n","")
s=s.replace('    /* Not a proc view: rewrites the property areas, which no proc hook can reach. */\n    { "spoof_prop", susfs_spoof_prop_init, susfs_spoof_prop_exit, false, -1 },\n',"")
s=s.replace("    { SUSFS_L_SPOOF_PROP, false },\n","")
p.write_text(s)
print("layer removed:", "SUSFS_L_SPOOF_PROP" not in s)
PY
cd $REPO && TOOLCHAIN=clang JOBS=8 bash tools/qemu/build_fork.sh android15-6.6 /root/kb/6.6 /tmp/fork-nolayer > /tmp/nolayer.log 2>&1; echo "build rc=$?"
ls -l /tmp/fork-nolayer/*.ko 2>/dev/null
cp -f /tmp/susfs_main.c.full $REPO/source/upstream-lkm/kernel/susfs_main.c
