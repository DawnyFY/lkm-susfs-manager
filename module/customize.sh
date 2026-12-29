#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# 安装脚本：KernelSU 系列（官方版 / SukiSU / ReSukiSU / KernelSU Next）、Magisk、APatch。
# 开机阶段：KernelSU 系列与 APatch 都有 boot-completed，Magisk 只有 service（late_start）。
# 注意：APatch 会把 MAGISK_VER_CODE 设成 27000，所以必须先认 APatch，否则会被误标成 Magisk。
IS_APATCH=0
if [ "$APATCH" = true ] || [ "$KERNELPATCH" = true ] || [ -n "$APATCH_VER" ] || [ -x /data/adb/ap/bin/apd ] || [ -x /data/adb/apd ]; then
    IS_APATCH=1
fi

if [ "$IS_APATCH" = "1" ] || [ "$KSU" = true ] || [ -n "$KSU_VER" ] || [ -n "$KSU_KERNEL_VER_CODE" ] || [ -d /data/adb/ksu ] \
    || [ -n "$MAGISK_VER_CODE" ] || [ -n "$MAGISK_VER" ] || [ -d /data/adb/magisk ]; then
    :
else
    abort "- 需要 KernelSU / SukiSU / ReSukiSU / KernelSU Next / Magisk / APatch 管理器"
fi
[ "$ARCH" = arm64 ] || abort "- 仅支持 arm64"

# 内核预检（只提示不阻断）：LKM 路线需要 CONFIG_MODULES/KALLSYMS；
# 内核直接编入 SUSFS 时不需要这些，模块只负责管理规则。
_cfg=""
if command -v zcat >/dev/null 2>&1 && [ -r /proc/config.gz ]; then
    _cfg=$(zcat /proc/config.gz 2>/dev/null)
fi
if [ -z "$_cfg" ] && [ -r /proc/config.gz ]; then
    for _bz in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
        if [ -x "$_bz" ]; then
            _cfg=$("$_bz" zcat /proc/config.gz 2>/dev/null)
            [ -n "$_cfg" ] && break
        fi
    done
fi
if [ -n "$_cfg" ]; then
    case "$_cfg" in
        *CONFIG_MODULES=y*) : ;;
        *) ui_print "- 注意：内核未开 CONFIG_MODULES，无法加载 SUSFS LKM；若内核已内置 SUSFS，本模块只管理规则" ;;
    esac
    case "$_cfg" in
        *CONFIG_MODULE_SIG_FORCE=y*) ui_print "- 注意：内核强制模块签名，自编译的 SUSFS LKM 可能被拒绝加载" ;;
    esac
    case "$_cfg" in
        *CONFIG_KALLSYMS=y*) : ;;
        *) ui_print "- 注意：内核缺少 CONFIG_KALLSYMS，SUSFS LKM 大概率加载失败" ;;
    esac
    case "$_cfg" in
        *CONFIG_KPROBES=y*) : ;;
        *) ui_print "- 注意：内核缺少 CONFIG_KPROBES，SUSFS LKM 的符号解析与隐藏能力会受限" ;;
    esac
fi

if [ "$IS_APATCH" = "1" ]; then
    ui_print "- 管理器: APatch ${APATCH_VER:-unknown}"
    ui_print "- APatch 未实机验证：本模块需要加载 SUSFS LKM，内核拒绝时会写进 load.log 并改写模块描述"
elif [ "$KSU" = true ] || [ -n "$KSU_VER" ] || [ -n "$KSU_KERNEL_VER_CODE" ]; then
    ui_print "- 管理器: ${KSU_VER:-KernelSU}"
elif [ -n "$MAGISK_VER" ]; then
    ui_print "- 管理器: Magisk $MAGISK_VER"
fi

# 升级时保留用户配置与规则清单：安装包里的 config 只是默认值，不能覆盖已改过的配置
# 先备份出厂模板：下面「保留配置」会用用户旧配置覆盖 config/pid_guard.conf，
# 而 1.2.8 的默认值迁移需要用到新模板本身
mkdir -p "$MODPATH/config" 2>/dev/null
_pg_tpl_bak="$MODPATH/config/.pid_guard.conf.new"
_copy_cfg_req() {
    cp -f "$1" "$2" 2>/dev/null && return 0
    abort "- 配置迁移失败: ${1##*/}，已停止安装"
}
[ -f "$MODPATH/config/pid_guard.conf" ] && _copy_cfg_req "$MODPATH/config/pid_guard.conf" "$_pg_tpl_bak"
INSTALLED=/data/adb/modules/susfs_allinone
[ "${SUSFS_TEST_HOOK:-0}" = "1" ] && [ -n "${SUSFS_TEST_INSTALLED:-}" ] && INSTALLED="$SUSFS_TEST_INSTALLED"
COPIED_CONFIG=0
if [ -d "$INSTALLED/config" ]; then
    for _f in config.ini pid_guard.conf prop_spoof.conf sus_path.txt sus_path_loop.txt sus_mount.txt try_umount.txt hide_modules.txt skip_hide.txt sus_map.txt allow_lkm_on_kernelpatch; do
        if [ -f "$INSTALLED/config/$_f" ]; then
            _copy_cfg_req "$INSTALLED/config/$_f" "$MODPATH/config/$_f" && COPIED_CONFIG=1 && ui_print "- 保留配置: $_f"
        fi
    done
    # 1.2.8：Probe PID Guard 默认改为关闭。只有旧配置仍是 1.2.7 出厂原样才迁移；
    # 用户改过的（改过 UID/comm 或显式设过 enabled）一律不动，避免把已开启的人悄悄关掉
    _pg="$MODPATH/config/pid_guard.conf"
    if [ -f "$_pg" ] && [ -f "$INSTALLED/config/pid_guard.conf" ]; then
        _pg_old="# Probe PID Guard
enabled=1
# comma-separated UID ranges
target_uids=99000-99999
# comma-separated comm prefixes, * suffix allowed
target_comms=probe-*,canProbe*,ivecheck*
# never match these comms
exclude_comms=nqiunativecheck"
        if [ "$(cat "$INSTALLED/config/pid_guard.conf" 2>/dev/null)" = "$_pg_old" ] && [ -f "$_pg_tpl_bak" ]; then
            _copy_cfg_req "$_pg_tpl_bak" "$_pg"
            ui_print "- Probe PID Guard 默认已改为关闭（旧配置为出厂原样，已迁移）"
        fi
    fi

    # 旧版只有 config.sh：安装时先迁移到 config.ini（只提取 KEY=VALUE，绝不 source）
    if [ ! -f "$INSTALLED/config/config.ini" ] && [ -f "$INSTALLED/config/config.sh" ]; then
        _dst="$MODPATH/config/config.ini"
        _tmp="$MODPATH/config/config.ini.migrate"
        _dropped=0
        : > "$_tmp" 2>/dev/null || abort "- 配置迁移失败: 创建临时文件失败"
        while IFS= read -r _line || [ -n "$_line" ]; do
            case "$_line" in
                ""|"#"*) printf '%s\n' "$_line" >> "$_tmp" || abort "- 配置迁移失败: 写入临时文件失败" ;;
                [A-Za-z_]*=*) printf '%s\n' "$_line" >> "$_tmp" || abort "- 配置迁移失败: 写入临时文件失败" ;;
                *) _dropped=$((_dropped + 1)) ;;
            esac
        done < "$INSTALLED/config/config.sh"
        if [ -s "$_tmp" ]; then
            # mv 失败必须中止：避免后续 cfg_ensure 用默认值静默覆盖用户旧配置
            if ! mv -f "$_tmp" "$_dst"; then
                rm -f "$_tmp"
                abort "- [!] 旧配置迁移失败（无法写入 config.ini），原 config.sh 已保留"
            else
                cp -f "$INSTALLED/config/config.sh" "$MODPATH/config/config.sh.bak" 2>/dev/null || ui_print "- [!] 备份 config.sh.bak 失败（不影响升级）"
                COPIED_CONFIG=1
                ui_print "- 已迁移旧配置 config.sh -> config.ini"
                [ "$_dropped" -gt 0 ] && ui_print "- 迁移时丢弃 $_dropped 行非 KEY=VALUE 内容"
            fi
        else
            rm -f "$_tmp"
        fi
    fi
    # 保留归属清单：丢了会让 replace_rules=1 退化为"按配置清理"；state 属可选运行态，失败仅告警
    mkdir -p "$MODPATH/state" 2>/dev/null
    if [ -s "$INSTALLED/state/install_key" ]; then
        if cp -f "$INSTALLED/state/install_key" "$MODPATH/state/install_key" 2>/dev/null; then
            chmod 600 "$MODPATH/state/install_key" 2>/dev/null
            ui_print "- 保留安装密钥"
        else
            ui_print "- [!] 保留运行状态失败: state/install_key（不影响升级）"
        fi
    fi
    for _sf in our_paths.txt hide_mounts_added.txt sus_map_added.txt hidden_apps_paths.txt migrated_avc_132 force_bl_unlocked crash_ack server_token; do
        if [ -f "$INSTALLED/state/$_sf" ]; then
            if cp -f "$INSTALLED/state/$_sf" "$MODPATH/state/$_sf" 2>/dev/null; then
                [ "$_sf" = "server_token" ] && chmod 600 "$MODPATH/state/server_token" 2>/dev/null
                ui_print "- 保留规则清单: state/$_sf"
            else
                ui_print "- [!] 保留运行状态失败: state/$_sf（不影响升级）"
            fi
        fi
    done
    _prev_ver=$(sed -n 's/^version=//p' "$INSTALLED/module.prop" 2>/dev/null | head -n 1)
    [ -n "$_prev_ver" ] || _prev_ver=$(cat "$INSTALLED/state/last_version" 2>/dev/null)
    [ -n "$_prev_ver" ] && printf '%s\n' "$_prev_ver" > "$MODPATH/state/last_version" 2>/dev/null || true
elif [ -f /data/adb/susfs4ksu/sus_path.txt ]; then
    # 首次安装：继承旧 susfs4ksu 的规则文件
    for _f in sus_path sus_mount try_umount; do
        if [ -f "/data/adb/susfs4ksu/$_f.txt" ]; then
            _copy_cfg_req "/data/adb/susfs4ksu/$_f.txt" "$MODPATH/config/$_f.txt" && COPIED_CONFIG=1
        fi
    done
    [ -s "$MODPATH/config/hide_modules.txt" ] || echo "kernelsu" > "$MODPATH/config/hide_modules.txt"
fi

# 安装时签发一次设备密钥；升级优先复用旧的，避免服务端标识变化。
# 只用于匿名标识/后续签名请求，不打印明文，文件权限 600；熵源失败必须中止安装。
mkdir -p "$MODPATH/state" 2>/dev/null
chmod 700 "$MODPATH/state" 2>/dev/null
if [ ! -s "$MODPATH/state/install_key" ]; then
    _ik=""
    _ik_rnd="${INSTALL_KEY_RANDOM:-/dev/urandom}"
    if [ -r "$_ik_rnd" ]; then
        _ik=$(dd if="$_ik_rnd" bs=32 count=1 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n')
        [ "${#_ik}" -eq 64 ] || _ik=$(od -An -N32 -tx1 "$_ik_rnd" 2>/dev/null | tr -d ' \n')
    fi
    case "$_ik" in *[!0-9a-fA-F]*|'') _ik="" ;; esac
    case "$_ik" in *[!0]*) ;; *) _ik="" ;; esac
    if [ "${#_ik}" -ne 64 ]; then
        abort "- 安装密钥熵源失败，拒绝使用固定/空 key"
    fi
    ( umask 077; printf '%s\n' "$_ik" > "$MODPATH/state/install_key" ) 2>/dev/null || abort "- 写入安装密钥失败"
    ui_print "- 已签发安装密钥"
fi
chmod 600 "$MODPATH/state/install_key" 2>/dev/null

# 用真实内核选 KMI（/proc/version 通常不受 uname 伪装影响）
REL=$(awk 'NR==1 { if ($3 ~ /^[0-9]+\.[0-9]+/ && $3 ~ /android[0-9]/) print $3 }' /proc/version 2>/dev/null)
[ -n "$REL" ] || REL=$(cat /proc/sys/kernel/osrelease 2>/dev/null)
[ -n "$REL" ] || abort "- 无法读取内核版本"
. "$MODPATH/kmi.sh"
KMI=$(select_kmi "$REL" "$MODPATH" 2>/dev/null) || KMI=""
if [ -z "$KMI" ]; then
    GUESS=$(guess_kmis "$REL" "$MODPATH" | tr '\n' ' ')
    PACKED=$(list_kmis "$MODPATH" | tr '\n' ' ')
    ui_print "- 未匹配内核: $REL"
    ui_print "- 已打包: $PACKED"
    ui_print "- 版本号疑似: $GUESS"
    ui_print "- 照常安装，之后在 WebUI 指定 KMI"
    # 刷写日志页会自动关闭，把结果落盘供稍后查看
    {
        echo "# 安装时内核匹配记录（刷写日志关掉后仍可查看）"
        echo "osrelease=$REL"
        echo "matched="
        echo "guessed=$GUESS"
        echo "packaged=$PACKED"
        echo "saved_at=$(date '+%F %T' 2>/dev/null)"
    } > "$MODPATH/install_kmi.txt" 2>/dev/null
# 同时写进模块描述，管理器卡片上直接可见
    awk -v d="⚠️ 未匹配内核 | $REL | 疑似: $GUESS" '
        /^description=/ { print "description=" d; next }
        { print }
    ' "$MODPATH/module.prop" > "$MODPATH/module.prop.tmp" 2>/dev/null
    mv -f "$MODPATH/module.prop.tmp" "$MODPATH/module.prop" 2>/dev/null
    ui_print "- 已写入 install_kmi.txt，稍后可在 WebUI 或 kmiinfo 查看"
fi
[ -n "$KMI" ] || KMI=unmatched
if [ "$KMI" != "unmatched" ]; then
    [ -s "$MODPATH/lib/susfs_guard_lkm-$KMI.ko" ] || abort "- 缺少 $KMI 的 LKM 文件"
    ui_print "- 内核 $REL -> $KMI"
else
    KMI=unknown
fi

# 只清理 lib 下不在标准清单里的多余 .ko（旧版本/手工残留）；标准 8 KMI 官方/fork/pid_guard 全部保留
if command -v find >/dev/null 2>&1; then
    _extra_kos=""
    _known_kmis="android12-5.10 android13-5.10 android13-5.15 android14-5.15 android14-6.1 android15-6.6 android16-6.12 android17-6.18"
    for _ko in $(find "$MODPATH/lib" -type f -name '*.ko' 2>/dev/null); do
        _rel=${_ko#"$MODPATH"/}
        _keep=0
        for _k in $_known_kmis; do
            case "$_rel" in
                "lib/susfs_guard_lkm-$_k.ko"|"lib/fork/susfs_guard_lkm-$_k.ko"|"lib/pid_guard/$_k/generic_pid_guard.ko") _keep=1 ;;
            esac
        done
        if [ "$_keep" = "0" ]; then
            rm -f "$_ko"
            _extra_kos="$_extra_kos $_rel"
        fi
    done
    [ -n "$_extra_kos" ] && ui_print "- 已清理多余 KO:$_extra_kos"
fi

set_perm_recursive "$MODPATH" 0 0 0755 0644
chmod 700 "$MODPATH/state" 2>/dev/null
chmod 600 "$MODPATH/state/install_key" 2>/dev/null
[ -f "$MODPATH/state/server_token" ] && chmod 600 "$MODPATH/state/server_token" 2>/dev/null
set_perm "$MODPATH/bin/susfs_insmod" 0 0 0755
set_perm "$MODPATH/bin/ksu_susfs_good" 0 0 0755

# 预计算 v2.4.0-r9 loader 的 probe map（需要可用 tracefs；失败不致命，首次 -p 加载会自行探测并缓存）
# 注意：已有本内核缓存或 LKM 已在运行时跳过 -P，避免在已挂钩内核上长时间阻塞安装；
# 首次全新安装时也必须限 15s 超时，并在超时后清理残留 tracefs 实例。
_pm_rel=$(uname -r 2>/dev/null || true)
if [ -n "$_pm_rel" ] && [ -s /data/adb/susfs_probe_map ] && grep -Fq -- "$_pm_rel" /data/adb/susfs_probe_map 2>/dev/null; then
    ui_print "- probe map 已存在缓存（$_pm_rel），跳过预计算"
elif [ -d /sys/module/susfs_guard_lkm ]; then
    ui_print "- SUSFS LKM 已在运行，跳过安装期 probe 预计算（重启加载时自动探测）"
else
    _pm_rc=1
    if command -v timeout >/dev/null 2>&1; then
        timeout -k 3 15 "$MODPATH/bin/susfs_insmod" -P >/dev/null 2>&1; _pm_rc=$?
    else
        "$MODPATH/bin/susfs_insmod" -P >/dev/null 2>&1; _pm_rc=$?
    fi
    if [ "$_pm_rc" = "0" ]; then
        ui_print "- 已预计算 probe map ($_pm_rel)"
    else
        if [ -d /sys/kernel/tracing/instances/pw0 ]; then
            echo 0 > /sys/kernel/tracing/instances/pw0/tracing_on 2>/dev/null || true
            rmdir /sys/kernel/tracing/instances/pw0 2>/dev/null || true
        fi
        ui_print "- 未预计算 probe map（rc=$_pm_rc）；首次 -p 加载时探测"
    fi
fi
for script in action.sh load.sh apply.sh ctl.sh post-fs-data.sh boot-completed.sh service.sh pid_guard.sh pid_guard_ctl.sh; do
    set_perm "$MODPATH/$script" 0 0 0755
done
touch "$MODPATH/skip_mount"

if [ "$KMI" = "unknown" ]; then
    ui_print "- 内核未匹配：本次未安装 LKM，重启后在 WebUI 指定 KMI 再加载"
else
    ui_print "- 已为 $KMI 安装 SUSFS LKM"
fi
if [ ! -d /sys/module/susfs_guard_lkm ] && { [ -e /proc/susfs_path ] || [ -e /proc/susfs_hide_mounts ]; }; then
    ui_print "- 检测到内核已提供 SUSFS 接口（/proc/susfs_*）：将只管理规则，不依赖外挂 LKM"
fi
ui_print "- 自带 WebUI：状态 / 配置 / 日志"
ui_print "- 重启后自动加载；也可在模块 Action 中手动加载"
if [ "$COPIED_CONFIG" = "1" ]; then
    ui_print "- 已保留现有规则配置"
else
    ui_print "- 首次安装；可在 WebUI 中导入旧 susfs4ksu 配置"
fi

# 安装期临时文件统一清理：
#  - .pid_guard.conf.new 是默认值迁移用的模板备份（全新安装时同样要清掉；
#    它曾在 if [ -d "$INSTALLED/config" ] 内，全新安装会残留）
#  - pid_guard.conf.tmp.* 是 1.2.7 时代写配置失败留下的残留
rm -f "$_pg_tpl_bak" "$MODPATH/config/.pid_guard.conf.new" 2>/dev/null
# 新旧两个目录都要清：保留配置只复制白名单文件，旧目录里的 tmp 不会进 $MODPATH
for _tmp in "$MODPATH"/config/pid_guard.conf.tmp.* "$INSTALLED"/config/pid_guard.conf.tmp.*; do
    [ -e "$_tmp" ] || continue
    rm -f "$_tmp" 2>/dev/null
done
true
