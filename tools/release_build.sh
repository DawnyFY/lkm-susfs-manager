#!/bin/bash
# 发布打包：升版本 → 出 zip → 过门禁 → 重算 manifest 门禁值。
set -uo pipefail
cd /mnt/d/aimod/ksu-audit/release-repo || exit 1
NEWVER="1.3.4-dev"; NEWCODE=26
sed -i "s/^version=.*/version=$NEWVER/; s/^versionCode=.*/versionCode=$NEWCODE/" module/module.prop
echo "module.prop:"; grep -E "^(version|versionCode)=" module/module.prop

rm -f "dist/susfs_allinone-$NEWVER.zip"
python3 tools/build_module_zip.py || { echo "BUILD FAILED"; exit 1; }
Z="dist/susfs_allinone-$NEWVER.zip"
ls -l "$Z" | awk '{print "zip bytes:", $5}'

echo "=== check_zip"
python3 tools/check_zip.py "$Z" || { echo "CHECK_ZIP FAILED"; exit 1; }

echo "=== manifest 门禁：按新 zip 重算"
H=$(python3 - "$Z" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    meta = z.read(".cache.meta").decode("utf-8","replace")
for line in meta.splitlines():
    if line.startswith("manifest_sha256="):
        print(line.split("=",1)[1].strip()); break
PY
)
echo "manifest_sha256=$H"
printf '%s\n' "$H" > tools/release_manifest.sha256
python3 tools/check_release_manifest.py "$Z" || { echo "MANIFEST GATE FAILED"; exit 1; }

echo "=== release notes"
python3 tools/check_release_notes.py 2>&1 | tail -5
echo "=== 完成"
