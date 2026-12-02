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
# 必须显式 LF：Windows 上 write_text 会写成 CRLF，check_no_crlf 会直接拦下，
# 而这一次是 release_sync.sh 在 Windows 侧跑完才发现（WSL 里跑一直没暴露）。
with open(doc, "w", encoding="utf-8", newline="\n") as fh:
    fh.write(new)
print(row)
