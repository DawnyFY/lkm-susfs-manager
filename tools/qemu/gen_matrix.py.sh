#!/bin/bash
set -u
REPO=/mnt/d/aimod/ksu-audit/release-repo
python3 - "$REPO" <<'PY'
import hashlib,json,os,re,sys,pathlib
repo=pathlib.Path(sys.argv[1])
kmi_order=["android12-5.10","android13-5.10","android13-5.15","android14-5.15","android14-6.1","android15-6.6","android16-6.12","android17-6.18"]
img={"android12-5.10":"/root/kb/trees/x-android12-5.10","android13-5.10":"/root/kb/trees/x-android13-5.10","android13-5.15":"/root/kb/trees/x-android13-5.15","android14-5.15":"/root/kb/trees/x-android14-5.15","android14-6.1":"/root/kb/trees/f-android14-6.1","android15-6.6":"/root/kb/6.6","android16-6.12":"/root/kb/trees/x-android16-6.12","android17-6.18":"/root/kb/trees/x-android17-6.18"}
def sha(p):
    h=hashlib.sha256()
    with open(p,"rb") as f:
        for b in iter(lambda: f.read(1<<20), b""): h.update(b)
    return h.hexdigest()
rows=[]
for k in kmi_order:
    ko=repo/"module/lib/fork"/f"susfs_guard_lkm-{k}.ko"
    log=pathlib.Path(f"/tmp/qemu-bl-matrix-20261201/{k}.log")
    base=pathlib.Path(f"/tmp/qemu-matrix-20261201/{k}.log")
    if not (ko.is_file() and log.is_file()): continue
    txt=log.read_text(errors="replace")
    m=re.search(r"^Evidence: (.+)$",txt,re.M)
    rows.append(dict(
        kmi=k,
        module_sha256=sha(ko), module_bytes=ko.stat().st_size,
        image_sha256=sha(os.path.join(img[k],"arch/arm64/boot/Image")),
        image_size=os.path.getsize(os.path.join(img[k],"arch/arm64/boot/Image")),
        suite="bl", assertions=len(re.findall(r"^QEMU_TEST PASS ",txt,re.M)),
        result="PASS" if "PASS: all 36 guest assertions" in txt else "FAIL",
        base_suite_assertions=len(re.findall(r"^QEMU_TEST PASS ",base.read_text(errors="replace"),re.M)) if base.is_file() else 0,
        base_suite_result="PASS" if base.is_file() and "PASS: all 16 guest assertions" in base.read_text(errors="replace") else "FAIL",
        run=m.group(1) if m else None,
        date="2026-12-01"))
out=repo/"docs/qemu-133-bl/matrix-20261201.json"
out.write_text(json.dumps(rows,indent=2,ensure_ascii=False)+"\n")
print("wrote",out,len(rows),"rows")
for r in rows: print(f"  {r['kmi']:<18} bl={r['assertions']} base={r['base_suite_assertions']} {r['result']}/{r['base_suite_result']}")
PY
