#!/usr/bin/env python3
"""把发布说明里的产物三元组同步成 dist 里 zip 的实测值（供发布前跑一次）。"""
import hashlib, io, re, sys, zipfile, pathlib

root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")
ver = re.search(r"^version=(\S+)", (root / "module/module.prop").read_text(encoding="utf-8"), re.M).group(1)
# 精确匹配，别用 glob 取第一个：dist 里同时有 1.3.3.zip 与 1.3.3-ui-fix.zip 时，
# '-' < '.' 会让旧包排在前面，导致把旧包的三元组写进发布说明（已出现过的实际故障）。
exact = root / "dist" / f"susfs_allinone-{ver}.zip"
if exact.is_file():
    z = exact
else:
    zips = sorted((root / "dist").glob(f"susfs_allinone-{ver}*.zip"),
                  key=lambda p: p.stat().st_mtime, reverse=True)
    if not zips:
        print(f"没有 {ver} 的产物")
        raise SystemExit(1)
    z = zips[0]
    print(f"注意：没有 {ver}.zip，退回使用 {z.name}（按 mtime 最新）")
data = z.read_bytes()
size = len(data)
sha = hashlib.sha256(data).hexdigest()
names = [n for n in zipfile.ZipFile(z).namelist() if not n.startswith(".cache") and not n.endswith("/")]
man_file = root / "tools/release_manifest.sha256"
man = man_file.read_text(encoding="utf-8").strip()[:8] if man_file.exists() else ""
repl = "产物 {:,} B / `{}` / manifest `{}…`（{} 文件）".format(size, sha, man, len(names))

# 预发布版本（1.3.4-dev）的产物三元组写在同一个版本的文档里：文档名按基础版本号取，
# 否则 RELEASE_NOTES_134-dev*.md 永远匹配不到，同步「更新 0 个文件」而门禁照旧失败。
base = ver.split("-")[0]
docs = list((root / "docs").glob("RELEASE_NOTES_%s*.md" % base.replace(".", "")))
changed = 0
for p in docs:
    s = p.read_text(encoding="utf-8")
    new = re.sub(r"产物 [0-9,]+ B[^\n]*?（\d+ 文件）", repl, s)
    if new != s:
        # 必须显式 LF：Windows 上 write_text 会写成 CRLF，直接被 check_no_crlf 抓
        with open(p, "w", encoding="utf-8", newline="\n") as f:
            f.write(new)
        changed += 1
# CHANGELOG 的「产物」行以前只能手改，必然漏。按当前版本重写该行（含 -dev 标签），
# 让 check_release_notes 的字节比对有东西可比。
cl = root / "CHANGELOG.md"
if cl.exists():
    s = cl.read_text(encoding="utf-8")
    row = re.compile(r"^\| %s(?:-[0-9A-Za-z.]+)? 产物 \|.*$" % re.escape(base), re.M)
    body = repl[len("产物 "):] if repl.startswith("产物 ") else repl
    new_row = "| %s 产物 | %s |" % (ver, body)
    new = row.sub(new_row, s, count=1)
    if new != s:
        with open(cl, "w", encoding="utf-8", newline="\n") as f:
            f.write(new)
        changed += 1
print(repl)
print(f"更新 {changed} 个文件")