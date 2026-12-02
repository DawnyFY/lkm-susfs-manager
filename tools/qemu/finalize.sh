#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
cd $REPO
python3 - <<PY
import hashlib,json,os,re,pathlib
repo=pathlib.Path("$REPO")
order=["android12-5.10","android13-5.10","android13-5.15","android14-5.15","android14-6.1","android15-6.6","android16-6.12","android17-6.18"]
img={"android12-5.10":"/root/kb/trees/x-android12-5.10","android13-5.10":"/root/kb/trees/x-android13-5.10","android13-5.15":"/root/kb/trees/x-android13-5.15","android14-5.15":"/root/kb/trees/x-android14-5.15","android14-6.1":"/root/kb/trees/f-android14-6.1","android15-6.6":"/root/kb/6.6","android16-6.12":"/root/kb/trees/x-android16-6.12","android17-6.18":"/root/kb/trees/x-android17-6.18"}
def sha(p):
    h=hashlib.sha256()
    f=open(p,"rb")
    for b in iter(lambda: f.read(1<<20), b""): h.update(b)
    return h.hexdigest()
rows=[]
for k in order:
    ko=repo/"module/lib/fork"/f"susfs_guard_lkm-{k}.ko"
    bl=pathlib.Path(f"/tmp/qemu-rerun/bl-{k}.log"); bs=pathlib.Path(f"/tmp/qemu-rerun/base-{k}.log")
    if not (ko.is_file() and bl.is_file()): continue
    t=bl.read_text(errors="replace"); b=bs.read_text(errors="replace")
    rows.append(dict(kmi=k, module_sha256=sha(ko), module_bytes=ko.stat().st_size,
        image_sha256=sha(os.path.join(img[k],"arch/arm64/boot/Image")),
        base_assertions=len(re.findall(r"^QEMU_TEST PASS ",b,re.M)),
        bl_assertions=len(re.findall(r"^QEMU_TEST PASS ",t,re.M)),
        result="PASS" if "PASS: all 36" in t and "PASS: all 16" in b else "FAIL", date="2026-12-01"))
out=repo/"docs/qemu-133-bl/matrix-20261201.json"
out.write_text(json.dumps(rows,indent=2,ensure_ascii=False)+"\n")
print("matrix rows:",len(rows),"all pass:",all(r["result"]=="PASS" for r in rows))
PY
python3 tools/build_module_zip.py 2>&1 | tail -3
python3 tools/check_zip.py 2>&1 | tail -3
