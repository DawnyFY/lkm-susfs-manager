#!/usr/bin/env python3
"""把 CHANGELOG 里当前版本的产物三元组行替换为 dist 里 zip 的实测值。"""
import hashlib, re, sys, pathlib, zipfile

root = pathlib.Path(__file__).resolve().parent.parent
prop = (root / "module/module.prop").read_text(encoding="utf-8")
ver = re.search(r"^version=(\S+)", prop, re.M).group(1)
# 必须精确匹配 susfs_allinone-{ver}.zip。以前是 glob(f"...{ver}*.zip") 取第一个：
# dist 里同时有 1.3.3.zip 和 1.3.3-ui-fix.zip 时，'-' < '.' 让 ui-fix 排前面，
# 于是把旧包的数字写进了 CHANGELOG（check_release_notes 有同一个坑，已单独修）。
exact = root / "dist" / f"susfs_allinone-{ver}.zip"
if exact.is_file():
    z = exact
else:
    cands = sorted((root / "dist").glob(f"susfs_allinone-{ver}*.zip"),
                   key=lambda p: p.stat().st_mtime, reverse=True)
    if not cands:
        raise SystemExit(f"dist 里没有 {ver} 的产物")
    z = cands[0]
    print(f"注意：没有 dist/susfs_allinone-{ver}.zip，退回使用 {z.name}（按 mtime 最新）")
data = z.read_bytes()
size = len(data); sha = hashlib.sha256(data).hexdigest()
names = [n for n in zipfile.ZipFile(z).namelist() if not n.endswith("/") and not n.startswith(".cache")]
# 与 build_module_zip / check_release_notes 共用同一份规则（tools/manifest_rule.py）。
# 以前这里自带一套「config/ 全跳过」的旧算法，算出的 manifest 与包内 .cache.meta 不一致，
# 于是 CHANGELOG 的数字永远对不上真实门禁值。
import os as _os, sys as _sys
_sys.path.insert(0, _os.path.dirname(_os.path.abspath(__file__)))
from manifest_rule import manifest_skip
lines = []
zf = zipfile.ZipFile(z)
for n in sorted(names):
    if manifest_skip(n):
        continue
    lines.append(hashlib.sha256(zf.read(n)).hexdigest() + "  " + n)
manifest = hashlib.sha256(("\n".join(lines) + "\n").encode()).hexdigest()

doc = root / "CHANGELOG.md"
text = doc.read_text(encoding="utf-8")
row = f"| {ver} 产物 | {size} B  `{sha}`  manifest `{manifest}`（{len(names)} 文件） |"
new, n = re.subn(rf"^\| {re.escape(ver)} 产物 \|.*$", row, text, flags=re.M)
if n == 0:
    new = text.replace(f"| {ver} | ", row + f"\n| {ver} | ", 1)
# 必须显式 LF：Windows 上 write_text 会写成 CRLF，check_no_crlf 会直接拦下，
# 而这一次是 release_sync.sh 在 Windows 侧跑完才发现（WSL 里跑一直没暴露）。
with open(doc, "w", encoding="utf-8", newline="\n") as fh:
    fh.write(new)
print(row)
