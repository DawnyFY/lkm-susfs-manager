#!/bin/sh
# 离线回归：pstore 崩溃归属判定
# 现场（vivo V2452A，1.2.9）：panic 栈在 zram 的 stat_readable_show，
# 但转储里含模块自己的加载日志 → 旧实现把这次崩溃认领成本模块的，暂停了自动加载。
set -u
REPO="$1"
ROOT="$REPO"
if [ -f "$REPO/module/module.prop" ]; then REPO="$REPO/module"; fi

TMP=$(mktemp -d)
MOD="$TMP/mod"
mkdir -p "$MOD/state" "$MOD/config"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }

PSTORE="$TMP/pstore"
mkdir -p "$PSTORE"
PS_DIR="$PSTORE"

# 让 common.sh 里的 _pstore_dir 指向临时目录
SUSFS_TEST_HOOK=1 PSTORE_DIR="$PS_DIR" MODDIR="$MOD" . "$REPO/common.sh" >/dev/null 2>&1

# 造一份「别人的崩溃」：模块加载日志 + Modules linked in 有本模块，但调用栈是 zram
cat > "$PS_DIR/console-ramoops-0" <<'DUMP'
[  109.250000] susfs_guard_lkm: init v2.3.0-gki ok
[  109.260000] susfs_guard_lkm: hooks installed, supercall taken over
[  127.990000] zram: Cannot change disksize for initialized device
[  142.060000] Unable to handle kernel NULL pointer dereference at virtual address 0000000000000028
[  142.060000] Internal error: Oops: 0000000096000005 [#1] PREEMPT SMP
[  142.060000] Modules linked in: susfs_guard_lkm(O) zram zsmalloc
[  142.060000] CPU: 3 PID: 9108 Comm: scene-daemon
[  142.060000] pc : stat_readable_show+0xb4/0x67c [zram]
[  142.060000] lr : stat_readable_show+0x68/0x67c [zram]
[  142.060000] Call trace:
[  142.060000]  stat_readable_show+0xb4/0x67c [zram]
[  142.060000]  dev_attr_show+0x20/0x50
[  142.060000]  sysfs_kf_seq_show+0x8c/0x120
DUMP

chk "别人的崩溃不算本模块" "$(pstore_crash_suspect && echo suspect || echo clear)" "clear"
chk "能取出出错函数" "$(pstore_fault_culprit "$PS_DIR/console-ramoops-0")" "stat_readable_show"
chk "外部崩溃可报告" "$([ -n "$(pstore_crash_foreign)" ] && echo yes || echo no)" "yes"

# 造一份「本模块的崩溃」：调用栈里真的有 susfs_guard_lkm
cat > "$PS_DIR/console-ramoops-1" <<'DUMP'
[   50.000000] Unable to handle kernel paging request at virtual address dead000000000000
[   50.000000] Modules linked in: susfs_guard_lkm(O) zram
[   50.000000] pc : susfs_guard_lkm+0x2a10/0x4000 [susfs_guard_lkm]
[   50.000000] Call trace:
[   50.000000]  susfs_guard_lkm+0x2a10/0x4000 [susfs_guard_lkm]
[   50.000000]  do_sys_openat2+0x98/0x120
DUMP

chk "栈里有本模块才算崩溃" "$(pstore_crash_suspect && echo suspect || echo clear)" "suspect"
chk "本模块崩溃不算外部" "$([ -z "$(pstore_crash_foreign)" ] && echo empty || echo has)" "empty"

# ack 之后不再报
FP=$(_pstore_fingerprint 2>/dev/null)
printf '%s\n' "$FP" > "$MOD/state/crash_ack"
chk "ack 之后不再判定" "$(pstore_crash_suspect && echo suspect || echo clear)" "clear"

# panic_on_oops=1：尾部 "Kernel panic - not syncing: Oops ..." 不能遮住前面的 CFI failure / Call trace
rm -f "$PS_DIR"/* "$MOD/state/crash_ack"
_PC_DONE=0
cat > "$PS_DIR/console-ramoops-0" <<'DUMP'
[    1.724364] CFI failure at do_one_initcall+0xd4/0x374 (target: init_module+0x0/0xe34 [generic_pid_guard]; expected type: 0x36b1c5a6)
[    1.726037] Internal error: Oops - CFI: 00000000f2008233 [#1] PREEMPT SMP
[    1.726707] Modules linked in: generic_pid_guard(OE+)
[    1.731111] pc : do_one_initcall+0xd4/0x374
[    1.740439] Call trace:
[    1.740761]  do_one_initcall+0xd4/0x374
[    1.746205] Kernel panic - not syncing: Oops - CFI: Fatal exception
DUMP
chk "panic_on_oops 尾部不遮蔽 CFI 归属" "$(pstore_crash_suspect && echo suspect || echo clear)" "suspect"

# 外部 Oops + panic_on_oops=1 尾部：仍判定为 external 且能提取出错函数
rm -f "$PS_DIR"/*
_PC_DONE=0
cat > "$PS_DIR/console-ramoops-0" <<'DUMP'
[  142.060000] Unable to handle kernel NULL pointer dereference at virtual address 0000000000000028
[  142.060000] Internal error: Oops: 0000000096000005 [#1] PREEMPT SMP
[  142.060000] Modules linked in: susfs_guard_lkm(O) zram zsmalloc
[  142.060000] pc : stat_readable_show+0xb4/0x67c [zram]
[  142.060000] Call trace:
[  142.060000]  stat_readable_show+0xb4/0x67c [zram]
[  142.065000] Kernel panic - not syncing: Oops: Fatal exception
DUMP
chk "panic_on_oops 外部崩溃仍不算自己" "$(pstore_crash_suspect && echo suspect || echo clear)" "clear"
chk "panic_on_oops 外部崩溃仍可取函数名" "$(pstore_crash_foreign)" "stat_readable_show"

# 干净设备：没有任何转储
rm -f "$PS_DIR"/*
_PC_DONE=0
chk "无转储时不判定" "$(pstore_crash_suspect && echo suspect || echo clear)" "clear"
chk "无转储时无外部崩溃" "$(pstore_crash_foreign)" ""

# 含 NUL 字节的 ramoops：不能因 grep 把文件判成 binary 而静默丢弃
rm -f "$PS_DIR"/*
_PC_DONE=0
printf '\0\0[    1.724364] CFI failure at do_one_initcall+0xd4/0x374 (target: init_module+0x0/0xe34 [generic_pid_guard]; expected type: 0x36b1c5a6)\n[    1.726037] Internal error: Oops - CFI: 00000000f2008233 [#1] PREEMPT SMP\n[    1.726707] Modules linked in: generic_pid_guard(OE+)\n[    1.740439] Call trace:\n[    1.740761]  do_one_initcall+0xd4/0x374\n[    1.746205] Kernel panic - not syncing: Oops - CFI: Fatal exception\n' > "$PS_DIR/console-ramoops-0"
chk "含 NUL 的 ramoops 仍能提取上下文" "$([ -n "$(pstore_fault_context "$PS_DIR/console-ramoops-0")" ] && echo non_empty || echo empty)" "non_empty"
chk "含 NUL 的 ramoops 仍能归属本模块" "$(pstore_crash_suspect && echo suspect || echo clear)" "suspect"

# 5.10/5.15 LLVM CFI 4 行崩溃头：CFI failure 与 Internal error 间夹着 cut here / kernel BUG
rm -f "$PS_DIR"/*
_PC_DONE=0
cat > "$PS_DIR/console-ramoops-0" <<'DUMP'
[   12.001000] CFI failure (target: 0xffffffc010234568 [susfs_guard_lkm]):
[   12.001100] ------------[ cut here ]------------
[   12.001200] kernel BUG at kernel/cfi.c:47!
[   12.001300] Internal error: Oops - BUG: 0 [#1] PREEMPT SMP
[   12.001400] Modules linked in: susfs_guard_lkm(O)
[   12.001500] pc : __cfi_slowpath_diag+0x120/0x180
[   12.001600] Call trace:
[   12.001700]  __cfi_slowpath_diag+0x120/0x180
[   12.001800] Kernel panic - not syncing: Oops - BUG: Fatal exception
DUMP
chk "5.10 CFI 4 行头保留 CFI failure 行" "$(pstore_fault_context "$PS_DIR/console-ramoops-0" | grep -c 'CFI failure')" "1"
chk "5.10 CFI 4 行头正确归属本模块" "$(pstore_crash_suspect && echo suspect || echo clear)" "suspect"
chk "5.10 CFI 4 行头不算外部崩溃" "$([ -z "$(pstore_crash_foreign)" ] && echo empty || echo has)" "empty"

rm -rf "$TMP"
[ "$fail" = 0 ] && echo "ALL PASS" || echo "HAS FAILURE"
exit "$fail"
