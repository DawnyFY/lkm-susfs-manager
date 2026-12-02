#!/bin/bash
# 构建树门禁：出包前必须证明「树里的 config == 该内核 vmlinux 里记录的 config」。
# 依据：/root/kb/6.6 曾被 -d DEBUG_INFO_BTF + olddefconfig 改动，生成头与旧 vmlinux /
# Module.symvers 不自洽；用它编出的 6.6 KO 在真机 init_module 阶段直接复位（ISS-013）。
# 用法：check_build_tree.sh KERNEL_TREE [KERNEL_TREE ...]
set -u
rc=0
for t in "$@"; do
    [ -d "$t" ] || { echo "FAIL $t: 不是目录"; rc=1; continue; }
    [ -r "$t/.config" ] || { echo "FAIL $t: 缺 .config"; rc=1; continue; }
    [ -r "$t/vmlinux" ] || { echo "FAIL $t: 缺 vmlinux，无法核对内核实际配置"; rc=1; continue; }

    if ! bash "$t/scripts/extract-ikconfig" "$t/vmlinux" > /tmp/.bt.$$ 2>/dev/null; then
        echo "FAIL $t: extract-ikconfig 失败（内核未启用 IKCONFIG）"
        rc=1; continue
    fi
    n=$(diff /tmp/.bt.$$ "$t/.config" | grep -c '^[<>]')
    if [ "$n" != "0" ]; then
        echo "FAIL $t: .config 与该内核实际配置相差 $n 行（禁止用它出包）"
        diff /tmp/.bt.$$ "$t/.config" | grep '^[<>]' | head -10 | sed 's/^/     /'
        rc=1
    else
        echo "OK   $t: config 与内核一致"
    fi

    # 配置必须在 vmlinux 之前定稿：晚于 vmlinux 说明树被改过，生成头可能已漂移
    if [ -r "$t/Module.symvers" ]; then
        c=$(stat -c %Y "$t/.config"); s=$(stat -c %Y "$t/Module.symvers")
        [ "$c" -gt "$s" ] && echo "WARN $t: .config 晚于 Module.symvers（须确认是本次恢复而非改动）"
    fi
done
rm -f /tmp/.bt.$$
[ "$rc" = 0 ] && echo "== 构建树门禁通过" || echo "== 构建树门禁未通过"
exit $rc
