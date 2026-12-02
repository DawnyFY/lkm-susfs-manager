#!/bin/bash
# Find files that were symlinks in git but got stored as plain text holding the target path.
ROOT=$1
python3 - "$ROOT" <<'PY'
import os,sys,re
root=sys.argv[1]; hits=[]
pat=re.compile(r"^\.{1,2}(/[A-Za-z0-9_.+/@-]+)+$")
for dp,dn,fn in os.walk(root):
    if "/.git" in dp: continue
    for f in fn:
        p=os.path.join(dp,f)
        try:
            if os.path.islink(p) or os.path.getsize(p)>200: continue
            raw=open(p,"rb").read()
        except Exception: continue
        try: t=raw.decode().strip()
        except Exception: continue
        if not pat.match(t): continue
        tgt=os.path.normpath(os.path.join(dp,t))
        if os.path.exists(tgt): hits.append((p,t))
print(len(hits))
for p,t in hits[:20]: print(p,"->",t)
PY
