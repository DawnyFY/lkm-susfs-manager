#!/usr/bin/env python3
"""把 CHANGELOG 里当前版本的产物三元组行替换为 dist 里 zip 的实测值。"""
import hashlib, re, sys, pathlib, zipfile

root = pathlib.Path(__file__).resolve().parent.parent
prop = (root / "module/module.prop").read_text(encoding="utf-8")
ver = re.search(r"^version=(\S+)", prop, re.M).group(1)
z = sorted((root / "dist").glob(f"susfs_allinone-{ver}*.zip"))[0]
data = z.read_bytes()
size = len(data); sha = hashlib.sha256(data).hexdigest()
names = [n for n in zipfile.ZipFile(z).namelist() if not n.endswith("/") and not n.startswith(".cache")]
SKIP_FILES = {"module.prop", ".cache.files", ".cache.meta", "customize.sh"}
lines = []
zf = zipfile.ZipFile(z)
for n in sorted(names):
    if n in SKIP_FILES or n.startswith(("config/", "state/")):
        continue
    lines.append(hashlib.sha256(zf.read(n)).hexdigest() + "  " + n)
manifest = hashlib.sha256(("\n".join(lines) + "\n").encode()).hexdigest()

doc = root / "CHANGELOG.md"
text = doc.read_text(encoding="utf-8")
row = f"| {ver} 产物 | {size} B  `{sha}`  manifest `{manifest}`（{len(names)} 文件） |"
new, n = re.subn(rf"^\| {re.escape(ver)} 产物 \|.*$", row, text, flags=re.M)
if n == 0:
    new = text.replace(f"| {ver} | ", row + f"\n| {ver} | ", 1)
doc.write_text(new, encoding="utf-8")
print(row)
