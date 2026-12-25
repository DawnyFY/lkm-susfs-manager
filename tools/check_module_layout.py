#!/usr/bin/env python3
"""校验 fork KO 的 struct module 布局与目标 KMI 的参考布局一致。

为什么需要这道门禁：
KO 里的 .gnu.linkonce.this_module 是内核 struct module 的一段镜像。内核按自己的
offsetof 读写这份结构；构建配置一旦与目标内核不同（CONFIG_DEBUG_INFO_BTF_MODULES
只是其中一项），字段就会整体错位，内核会按错误的偏移写这块内存。

本工具的判定边界（不要超出它下结论）：
- 只验证 this_module 段大小与 init_module / cleanup_module 两个重定位偏移；
- 不等于完整 ABI 兼容，也不验证 CFI 类型哈希、符号 CRC、结构外的其它接口；
- 加载成功、vermagic 相符、CRCs 为空，都不能反证布局正确。

基准来源（REFERENCE）：
来自按 Android GKI 配置（含 CONFIG_DEBUG_INFO_BTF(_MODULES)=y）构建同一份源码后
实测的段落，保存在 tools/layout_reference.json。该文件自带 provenance 字段，
必须能指向产生它的构建记录；没有 provenance 的表只能当本地断言，不能当权威。
用 --btf 可拿运行内核导出的 BTF 交叉核对表中的 struct module 成员偏移。
"""
import argparse
import json
import os
import struct
import sys

TARGET = ".gnu.linkonce.this_module"
WANT = {"init_module": "init", "cleanup_module": "exit"}
DEFAULT_REF = os.path.join(os.path.dirname(os.path.abspath(__file__)), "layout_reference.json")


def read_elf(path):
    with open(path, "rb") as fh:
        data = fh.read()
    if data[:4] != b"\x7fELF" or data[4] != 2:
        raise ValueError("not an ELF64 file")
    if struct.unpack_from("<H", data, 0x12)[0] != 183:
        raise ValueError("not an aarch64 ELF")
    shoff = struct.unpack_from("<Q", data, 0x28)[0]
    shentsize, shnum, shstrndx = struct.unpack_from("<HHH", data, 0x3A)
    if shentsize < 64 or shnum == 0 or shstrndx >= shnum:
        raise ValueError("bad section header table")
    sections = []
    for i in range(shnum):
        off = shoff + i * shentsize
        name, stype = struct.unpack_from("<II", data, off)
        offset, size = struct.unpack_from("<QQ", data, off + 0x18)
        link, info = struct.unpack_from("<II", data, off + 0x28)
        entsize = struct.unpack_from("<Q", data, off + 0x38)[0]
        sections.append({"index": i, "name_off": name, "type": stype, "offset": offset,
                         "size": size, "link": link, "info": info, "entsize": entsize})
    strtab = sections[shstrndx]
    for sec in sections:
        start = strtab["offset"] + sec["name_off"]
        end = data.index(b"\0", start)
        sec["name"] = data[start:end].decode("utf-8", "replace")
    return data, sections


def layout(path):
    """返回 (this_module 段大小, {init: 偏移, exit: 偏移}, 是否有 __versions)。"""
    data, sections = read_elf(path)
    target = next((s for s in sections if s["name"] == TARGET), None)
    if target is None:
        raise ValueError("缺少 %s 段" % TARGET)
    rela = next((s for s in sections if s["type"] == 4 and s["info"] == target["index"]), None)
    if rela is None:
        raise ValueError("缺少 %s 的重定位表" % TARGET)
    symtab = sections[rela["link"]]
    strtab = sections[symtab["link"]]
    found = {}
    step = rela["entsize"] or 24
    for pos in range(rela["offset"], rela["offset"] + rela["size"], step):
        r_offset, r_info = struct.unpack_from("<QQ", data, pos)
        sym = symtab["offset"] + (r_info >> 32) * symtab["entsize"]
        name_off = struct.unpack_from("<I", data, sym)[0]
        start = strtab["offset"] + name_off
        end = data.index(b"\0", start)
        symbol = data[start:end].decode("utf-8", "replace")
        if symbol in WANT:
            found[WANT[symbol]] = r_offset
    missing = sorted(set(WANT.values()) - set(found))
    if missing:
        raise ValueError("缺少重定位: %s" % ", ".join(missing))
    has_versions = any(s["name"] == "__versions" and s["size"] > 0 for s in sections)
    return target["size"], found, has_versions


def parse_btf_module(path):
    """从内核 BTF 读取 struct module 的 size 与成员比特偏移。"""
    with open(path, "rb") as fh:
        data = fh.read()
    magic, version, _flags, hdr_len = struct.unpack_from("<HBBI", data, 0)
    if magic != 0xEB9F:
        raise ValueError("不是 BTF 文件")
    type_off, type_len = struct.unpack_from("<II", data, 8)
    str_off, str_len = struct.unpack_from("<II", data, 16)
    types = data[hdr_len + type_off: hdr_len + type_off + type_len]
    strs = data[hdr_len + str_off: hdr_len + str_off + str_len]

    def s(off):
        end = strs.index(b"\0", off)
        return strs[off:end].decode("utf-8", "replace")

    pos, tid = 0, 1
    while pos < len(types):
        name_off, info, size = struct.unpack_from("<III", types, pos)
        kind = (info >> 24) & 0x1F
        vlen = info & 0xFFFF
        pos += 12
        if kind == 4 and s(name_off) == "module":
            members = {}
            for i in range(vlen):
                m_name, _m_type, m_off = struct.unpack_from("<III", types, pos + i * 12)
                members[s(m_name)] = m_off // 8
            return size, members
        # 跳过额外数据
        if kind in (1,):  # INT
            pos += 4
        elif kind in (3,):  # ARRAY
            pos += 12
        elif kind in (4, 5):  # STRUCT / UNION
            pos += vlen * 12
        elif kind == 6:  # ENUM
            pos += vlen * 8
        elif kind == 13:  # FUNC_PROTO
            pos += vlen * 8
        elif kind == 14:  # VAR
            pos += 4
        elif kind == 15:  # DATASEC
            pos += vlen * 12
        elif kind == 17:  # DECL_TAG
            pos += 4
        elif kind == 19:  # ENUM64
            pos += vlen * 12
        tid += 1
    raise ValueError("BTF 中找不到 struct module")


def kmi_of(path):
    norm = path.replace("\\", "/")
    if "/pid_guard/" in norm or norm.startswith("lib/pid_guard/"):
        return os.path.basename(os.path.dirname(norm))
    name = os.path.basename(norm)
    if name.startswith("susfs_guard_lkm-"):
        name = name[len("susfs_guard_lkm-"):]
    return name[:-3] if name.endswith(".ko") else name


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("kos", nargs="*")
    ap.add_argument("--zip", help="直接校验发布包内的 fork KO（不经工作树）")
    ap.add_argument("--reference", default=DEFAULT_REF)
    ap.add_argument("--btf", help="运行内核导出的 BTF，用于交叉核对参考表")
    ap.add_argument("--btf-kmi", default="android15-6.6",
                    help="该 BTF 对应的 KMI（默认 android15-6.6），其它 KMI 不参与交叉核对")
    ap.add_argument("--allow-unknown-kmi", action="store_true",
                    help="参考表里没有的 KMI 只告警（默认按失败处理，避免假阳性通过）")
    args = ap.parse_args(argv[1:])

    targets = list(args.kos)
    tmpdir = None
    if args.zip:
        import tempfile
        import zipfile
        tmpdir = tempfile.mkdtemp(prefix="layout-", dir="/tmp")
        with zipfile.ZipFile(args.zip) as zf:
            names = [n for n in zf.namelist()
                     if (n.startswith("lib/fork/susfs_guard_lkm-") or n.startswith("lib/pid_guard/"))
                     and n.endswith(".ko")]
            if not names:
                print("FAIL 包内没有 fork / pid_guard KO: %s" % args.zip)
                return 1
            for name in names:
                if name.startswith("lib/pid_guard/"):
                    kdir = os.path.dirname(name).split("/")[-1]
                    sub = os.path.join(tmpdir, "pid_guard", kdir)
                    os.makedirs(sub, exist_ok=True)
                    out = os.path.join(sub, os.path.basename(name))
                else:
                    out = os.path.join(tmpdir, os.path.basename(name))
                with open(out, "wb") as fh, zf.open(name) as src:
                    fh.write(src.read())
                targets.append(out)
    if not targets:
        print("FAIL 没有要校验的 KO")
        return 1

    with open(args.reference, "r", encoding="utf-8") as fh:
        ref_doc = json.load(fh)
    table = ref_doc.get("kmi", {})
    provenance = ref_doc.get("provenance", "")
    if not provenance:
        print("WARN 参考表没有 provenance 字段：下面的判定只是本地断言，不能当权威依据")

    btf_size = btf_members = None
    if args.btf:
        btf_size, btf_members = parse_btf_module(args.btf)
        print("BTF %s: struct module size=%d, init=0x%x, exit=0x%x"
              % (args.btf, btf_size, btf_members.get("init", -1), btf_members.get("exit", -1)))

    failures = 0
    for path in targets:
        kmi = kmi_of(path)
        try:
            size, offs, has_versions = layout(path)
        except (ValueError, OSError) as exc:
            print("FAIL %-20s 解析失败: %s" % (kmi, exc))
            failures += 1
            continue
        want = table.get(kmi)
        if want is None:
            note = "WARN" if args.allow_unknown_kmi else "FAIL"
            print("%s %-20s 参考表无该 KMI（size=%d init=0x%x exit=0x%x）"
                  % (note, kmi, size, offs["init"], offs["exit"]))
            if note == "FAIL":
                failures += 1
            continue

        problems = []
        if size != want["size"]:
            problems.append("段大小 %d != 参考 %d" % (size, want["size"]))
        for field in ("init", "exit"):
            if offs[field] != want[field]:
                problems.append("%s 0x%x != 参考 0x%x" % (field, offs[field], want[field]))

        if args.btf and kmi == args.btf_kmi:
            if size != btf_size:
                problems.append("段大小与 BTF struct module(%d) 不符" % btf_size)
            for field in ("init", "exit"):
                if offs[field] != btf_members.get(field):
                    problems.append("%s 与 BTF 偏移 0x%x 不符" % (field, btf_members.get(field, -1)))

        crc = "" if has_versions else "  [__versions 为空: 内核不做 CRC 校验，加载成功不代表 ABI 相符]"
        if problems:
            print("FAIL %-20s %s%s" % (kmi, "; ".join(problems), crc))
            failures += 1
        else:
            print("OK   %-20s size=%d init=0x%x exit=0x%x%s"
                  % (kmi, size, offs["init"], offs["exit"], crc))

    if failures:
        print()
        print("结论：%d 个产物未通过布局校验。" % failures)
        print("注意：通过本检查也只代表 this_module 段大小与两个重定位偏移相符，")
        print("不代表 CFI 类型哈希、符号 CRC 或结构外接口兼容。")
        return 1
    print()
    print("结论：所有产物与参考表一致（范围仅限 this_module 段大小与 init/exit 偏移）。")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
