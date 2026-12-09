#!/bin/sh
# 离线回归：保存路径不得「假成功」，解析器必须一致，状态字段必须可用。
# 全部用临时 fixture + 命令 shim，绝不接触真实模块目录或设备。
set -u
REPO="$1"
ROOT="$REPO"
if [ -f "$REPO/module/module.prop" ]; then REPO="$REPO/module"; fi
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
M="$T/mod"
mkdir -p "$M/config" "$M/state" "$M/lib/fork" "$T/bin"
for f in ctl.sh common.sh; do
    sed "s#/data/adb/modules/susfs_allinone#$M#g" "$REPO/$f" > "$M/$f"
done
printf 'fixture-boot\n' > "$T/boot"
export PROC_BOOT_ID_FILE="$T/boot"
REAL_MV=$(command -v mv)
REAL_TOUCH=$(command -v touch)
export REAL_MV REAL_TOUCH

fail=0
ok() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 expect=[$3] got=[$2]"; fail=1; fi; }

# --- shim: 可注入失败的 mv / touch（只对目标路径生效）
cat > "$T/bin/mv" <<'EOF'
#!/bin/sh
case "${FAULT:-}:${3:-}" in
    setfile:*sus_path.txt) exit 5 ;;
esac
exec "$REAL_MV" "$@"
EOF
cat > "$T/bin/touch" <<'EOF'
#!/bin/sh
case "${FAULT:-}:${1:-}" in
    marker:*disable_autoload) exit 6 ;;
esac
exec "$REAL_TOUCH" "$@"
EOF
chmod +x "$T/bin/mv" "$T/bin/touch"

b64() { printf '%s' "$1" | base64 | tr -d '\n'; }

# 1) auto_load=0 时标记文件写不进去 → 不能报 saved
printf 'auto_load=1\n' > "$M/config/config.ini"
FAULT=marker PATH="$T/bin:$PATH" sh "$M/ctl.sh" set_config "$(b64 'auto_load=0')" > "$T/o1" 2>&1
rc=$?
ok "标记同步失败 rc 非零" "$rc" "1"
ok "标记同步失败不报 saved" "$(grep -c '^saved$' "$T/o1")" "0"
ok "标记同步失败原因清晰" "$(grep -c 'marker' "$T/o1")" "1"

# 2) 正常保存仍然成功
PATH="$PATH" sh "$M/ctl.sh" set_config "$(b64 'auto_load=0')" > "$T/o2" 2>&1
ok "正常保存 rc=0" "$?" "0"
ok "正常保存报 saved" "$(grep -c '^saved$' "$T/o2")" "1"
ok "auto_load=0 生成 disable_autoload" "$([ -f "$M/disable_autoload" ] && echo yes || echo no)" "yes"

# 3) set_file 的 mv 失败 → 不能报 saved
FAULT=setfile PATH="$T/bin:$PATH" sh "$M/ctl.sh" set_file sus_path "$(b64 '/data/x')" > "$T/o3" 2>&1
rc=$?
ok "规则写入失败 rc 非零" "$rc" "1"
ok "规则写入失败不报 saved" "$(grep -c '^saved$' "$T/o3")" "0"
ok "规则写入失败清理临时文件" "$(find "$M/config" -name 'sus_path.txt.tmp' | wc -l | tr -d ' ')" "0"

# 4) 已知布尔键写坏值必须被拒绝
sh "$M/ctl.sh" set_config "$(b64 'auto_load=garbage')" > "$T/o4" 2>&1
rc=$?
ok "布尔键坏值 rc 非零" "$rc" "1"
ok "布尔键坏值提示明确" "$(grep -c 'auto_load must be 0 or 1' "$T/o4")" "1"
ok "布尔键坏值不落盘" "$(grep -c '^auto_load=garbage$' "$M/config/config.ini")" "0"

# 5) 未知键仍放行（兼容旧配置）
sh "$M/ctl.sh" set_config "$(b64 'custom_key=abc')" > "$T/o5" 2>&1
ok "未知键保存 rc=0" "$?" "0"

# 6) cfg_get / cfg_load 对 TAB 注释给出一致结果
printf 'auto_load=1\t# off\n' > "$M/config/config.ini"
parity=$(MODDIR="$M" CONFIG="$M/config" STATE="$M/state" sh -c '. "$MODDIR/common.sh"; _g=$(cfg_get auto_load); cfg_load; printf "%s|%s" "$_g" "${auto_load:-}"')
ok "TAB 注释解析一致" "$parity" "1|1"
printf 'spoof_uname_version=#1 SMP PREEMPT\n' > "$M/config/config.ini"
sharp=$(MODDIR="$M" CONFIG="$M/config" STATE="$M/state" sh -c '. "$MODDIR/common.sh"; cfg_get spoof_uname_version')
ok "值内 # 不被当注释" "$sharp" "#1 SMP PREEMPT"

# 7) get_config 在只有 default 的全新安装上必须自愈，而不是 rc=1 空输出
rm -f "$M/config/config.ini"
printf 'auto_load=1\nmarker_from_default=yes\n' > "$M/config/config.ini.default"
out=$(sh "$M/ctl.sh" get_config 2>&1)
rc=$?
ok "get_config 自愈 rc=0" "$rc" "0"
ok "get_config 返回默认内容" "$(printf '%s' "$out" | grep -c 'marker_from_default=yes')" "1"
ok "get_config 生成了 config.ini" "$([ -f "$M/config/config.ini" ] && echo yes || echo no)" "yes"

# 8) lkm_size 跟随实际候选：fork 开启时取 fork 包
printf 'abc' > "$M/lib/susfs_guard_lkm-test.ko"
printf 'fork-bytes!' > "$M/lib/fork/susfs_guard_lkm-test.ko"
pick=$(MODDIR="$M" CONFIG="$M/config" STATE="$M/state" use_fork_lkm=1 sh -c '. "$MODDIR/common.sh"; lkm_pick_ko test')
ok "fork 开启选 fork 包" "$pick" "$M/lib/fork/susfs_guard_lkm-test.ko"
pick2=$(MODDIR="$M" CONFIG="$M/config" STATE="$M/state" use_fork_lkm=0 sh -c '. "$MODDIR/common.sh"; lkm_pick_ko test')
ok "fork 关闭选官方包" "$pick2" "$M/lib/susfs_guard_lkm-test.ko"


# 9) replace_rules 是三值枚举（0/1/2），不能被当成布尔拒掉
sh "$M/ctl.sh" set_config "$(b64 'replace_rules=2')" > "$T/o9a" 2>&1
ok "replace_rules=2 可保存" "$?" "0"
sh "$M/ctl.sh" set_config "$(b64 'replace_rules=3')" > "$T/o9b" 2>&1
rc=$?
ok "replace_rules=3 被拒" "$rc" "1"
ok "replace_rules 越界提示" "$(grep -c 'replace_rules must be 0, 1 or 2' "$T/o9b")" "1"
sh "$M/ctl.sh" set_config "$(b64 'replace_rules=1')" > /dev/null 2>&1
ok "replace_rules=1 可保存" "$(grep -c '^replace_rules=1$' "$M/config/config.ini")" "1"


# 10) 等号两侧带空格的旧配置：替换而不是追加重复键
# 这两个断言要直接调 common.sh 里的函数（其余断言走 ctl.sh 子进程）
MODDIR="$M"; CONFIG="$M/config"; STATE="$M/state"
. "$M/common.sh" >/dev/null 2>&1
printf 'use_fork_lkm = 0\nauto_load=1\n' > "$M/config/config.ini"
cfg_stage_key "$M/config/config.ini" use_fork_lkm 1
ok "带空格旧行被替换" "$(grep -c 'use_fork_lkm' "$M/config/config.ini")" "1"
ok "替换为规范形式" "$(grep -c '^use_fork_lkm=1$' "$M/config/config.ini")" "1"
ok "cfg_get 读回 1" "$(cfg_get use_fork_lkm 0)" "1"


# 11) 功能级开关：请求了但当前 LKM 无该参数时返回 2（unsupported），不是失败
( . "$M/common.sh" >/dev/null 2>&1
  kernel_bl_hide=1; apply_kernel_bl_hide >/dev/null 2>&1; echo "bh1=$?"
  kernel_bl_hide=0; apply_kernel_bl_hide >/dev/null 2>&1; echo "bh0=$?"
  prop_spoof=1; apply_prop_spoof >/dev/null 2>&1; echo "ps1=$?"
  prop_spoof=0; apply_prop_spoof >/dev/null 2>&1; echo "ps0=$?"
) > "$T/unsup.out" 2>&1
ok "kernel_bl_hide 请求1无参数 → 2" "$(grep -c 'bh1=2' "$T/unsup.out")" "1"
ok "kernel_bl_hide 请求0无参数 → 0" "$(grep -c 'bh0=0' "$T/unsup.out")" "1"
ok "prop_spoof 请求1无参数 → 2" "$(grep -c 'ps1=2' "$T/unsup.out")" "1"
ok "prop_spoof 请求0无参数 → 0" "$(grep -c 'ps0=0' "$T/unsup.out")" "1"


# 12) proc_view：无该参数时返回 2（unsupported），配置 0 时返回 0
( . "$M/common.sh" >/dev/null 2>&1
  proc_view=1; apply_proc_view >/dev/null 2>&1; echo "pv1=$?"
  proc_view=0; apply_proc_view >/dev/null 2>&1; echo "pv0=$?"
) > "$T/pv.out" 2>&1
ok "proc_view 请求1无参数 → 2" "$(grep -c 'pv1=2' "$T/pv.out")" "1"
ok "proc_view 请求0无参数 → 0" "$(grep -c 'pv0=0' "$T/pv.out")" "1"
DEF="$REPO/config/config.ini.default"
[ -f "$DEF" ] || DEF="$REPO/module/config/config.ini.default"
ok "配置默认值 0" "$(grep -c '^proc_view=0$' "$DEF")" "1"

if [ "$fail" = 0 ]; then echo "ALL PASS"; exit 0; fi
echo "HAS FAILURE"; exit 1
