#!/bin/bash
ROOT=$1
python3 - "$ROOT" <<'PY'
import os,sys,re
root=sys.argv[1]
pat=re.compile(r"^\.{1,2}(/[A-Za-z0-9_.+/@-]+)+$")
n=0; arm=[]
for dp,dn,fn in os.walk(root):
    if "/.git" in dp: continue
    for f in fn:
        p=os.path.join(dp,f)
        try:
            if os.path.islink(p) or os.path.getsize(p)>200: continue
            t=open(p,"rb").read().decode().strip()
        except Exception: continue
        if not pat.match(t): continue
        tgt=os.path.normpath(os.path.join(dp,t))
        if not os.path.exists(tgt): continue
        n+=1
        if "arm64/tools" in p: arm.append((p,t))
        try:
            os.unlink(p); os.symlink(os.path.relpath(tgt,dp),p)
        except Exception as e:
            print("fail",p,e)
print("fixed symlinks:",n)
for p,t in arm: print("  arm64:",os.path.basename(p),"->",t)
PY
