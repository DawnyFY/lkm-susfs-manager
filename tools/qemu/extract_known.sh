#!/bin/bash
# 解出发布包里的 fork 产物，并与 provenance.json 登记的哈希对比。
# 以前这里硬编码 1.3.3-ui-fix.zip 与 known-good 2a9fb55a…，包一换就必然对不上。
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
VER=$(sed -n 's/^version=//p' "$REPO/module/module.prop")
Z="$REPO/dist/susfs_allinone-$VER.zip"
[ -f "$Z" ] || { echo "找不到 $Z"; exit 1; }

rm -rf /tmp/uifix; mkdir -p /tmp/uifix
unzip -o -q "$Z" "lib/fork/*" -d /tmp/uifix
ls -l /tmp/uifix/lib/fork/ | head -10

KO=lib/fork/susfs_guard_lkm-android15-6.6.ko
ACT=$(sha256sum "/tmp/uifix/$KO" | cut -d' ' -f1)
EXP=$(python3 - "$REPO" "$KO" <<'PY'
import json, sys, pathlib
root, key = pathlib.Path(sys.argv[1]), sys.argv[2]
data = json.loads((root / "provenance.json").read_text(encoding="utf-8"))
comp = [c for c in data["components"] if c.get("name", "").startswith("SUSFS fork build")][0]
print(comp["assets_sha256"].get(key, ""))
PY
)
echo "=== 6.6 哈希对比"
echo "  包内:       $ACT"
echo "  provenance: ${EXP:-（未登记）}"
if [ -n "$EXP" ]; then
    if [ "$ACT" = "$EXP" ]; then echo "  一致"; else echo "  不一致（provenance 与包内产物不同）"; fi
fi
echo "=== devicetree 字样: $(strings -a "/tmp/uifix/$KO" | grep -c devicetree)"
echo "=== spoof_prop 字样: $(strings -a "/tmp/uifix/$KO" | grep -c spoof_prop)"
