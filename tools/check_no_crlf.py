#!/usr/bin/env python3
"""Fail if any shipped text file contains CR bytes."""
import sys
from pathlib import Path

# .default/.ini/.conf 必须在内：它们随包发出并直接决定设备行为，
# 而模块历史上正因带 CR 的配置出现过 MODDIR 异常。
SUFFIXES = {".sh", ".prop", ".js", ".css", ".html", ".json", ".txt", ".md", ".symbols", ".default", ".ini", ".conf"}
SKIP_DIRS = {".git", "dist", "__pycache__", ".github", "node_modules", ".vite"}

base = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent
bad = []
for p in base.rglob("*"):
    if not p.is_file() or p.suffix not in SUFFIXES:
        continue
    if any(part in SKIP_DIRS for part in p.relative_to(base).parts):
        continue
    if b"\r" in p.read_bytes():
        bad.append(p.relative_to(base).as_posix())

if bad:
    print("CR bytes found in:")
    for f in bad:
        print("  " + f)
    sys.exit(1)
print("no CR bytes in shipped text files")