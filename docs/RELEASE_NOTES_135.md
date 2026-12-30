# LKM SUSFS管理器 v1.3.5

> 产物 45,546,740 B / `f8edebe634c5ec3ee5c3c5ebb0e40c7d0f396fb6d9ed8dddcd55a452316888fd` / manifest `fb754241…`（71 文件）

1.3.5 新增元旦红金主题（`newyear`，默认隐藏，仅 12 月 31 日–1 月 3 日解锁并弹窗询问是否切换）与节日徽章，在 fork LKM 中修复 `LSPosed v2.x` 管理器在隐藏 `/data/adb` 时的闪退冲突，修复 fork LKM `spoof_prop` 在 CFI 内核上的必现 panic 重启及 `bl_hide`/`proc_view`/`generic_pid_guard` 在 5.10/5.15 LLVM-CFI + BTI 内核上的 `kretprobe` 崩溃风险，并为 `generic_pid_guard` 增加独立防崩溃循环守卫与 pstore 日志导出。

## 新：元旦红金主题（`newyear`）与节日徽章

- 关于页「主题」新增第三套主题 **「元旦红金 / New Year」**（默认仍为冷蓝 `cool`），支持浅色（暖象牙底 `#faf5f2` + 朱红 `#c81e3a` + 香槟金 `#c98a2c`）与深色（曜石酒红 `#120a0b` + `#f0485e` + `#f0b85b`）模式。
- 默认隐藏该主题选项，仅在 **12 月 31 日（元旦前一天）– 1 月 3 日** 开放选择，并在打开 WebUI 时弹窗询问一次是否切换为「元旦红金」（每个元旦季仅提示一次，不与首次配置向导重叠）；节后自动回退至切换前的常规主题（冷蓝或暖灰）。
- 卡片顶部金线与暖红晨光、红金渐变主按钮、金边标签及绯红激活页签；未使用 `backdrop-filter` 或外壳 `fixed`/`sticky`，保持与老 WebView 兼容。
- 仍支持 `?theme=newyear` 随时临时预览（不写入 `localStorage`）。
- 新增响应式 `activeTheme` 与节日徽章联动：切换至「元旦红金」主题立即显示「🎉 元旦快乐 / 🎉 Happy New Year」；其他主题下在 12 月 24–26 日显示圣诞徽章、12 月 31 日–1 月 3 日显示元旦徽章。
- 新增独立 **「导航栏位置 / Navigation bar」** 设置（默认「底部」，可切至「顶部」，支持 `?nav=top|bottom` 临时预览）：导航栏位置不再随主题切换跳动，继续保持 `order` 布局（无外壳 `fixed`/`sticky`）。

## 修复：fork LKM `spoof_prop` CFI panic 重启与 `kretprobe` 跳板桩问题

- **根因（反汇编全 8 套 fork KO 实锤）**：`spoof_prop.c` 通过 `kallsyms` 运行时解析的 6 个函数指针（`filp_open`、`filp_close`、`kernel_read`、`pagecache_get_page`、`__folio_put`、`__put_page`）此前未包 `__nocfi noinline`。在 `5.10 / 5.15` LLVM CFI 内核上产出 11–14 处 `__cfi_slowpath` / `__cfi_slowpath_diag`（写入 `prop_spoof=1` 即触发 `CFI failure` panic 硬重启）；在 `6.1+` kCFI 内核上同样存在 `brk #0x8228` trap 风险。
- **修复**：
  - 将 `spoof_prop.c` 全部 6 个运行时函数指针封装为 `static __nocfi noinline` 包装函数，并在 `< 5.16` `drop_page()` 中补齐 `compound_head(pg)`；
  - `bl_hide.c`、`proc_view.c` 与 `generic_pid_guard.c` 在注册 `kretprobe` 前安全跟进 ARM64 LLVM-CFI 跳板桩（`[bti]; b <imm26>`）到真实函数体，避免在 BTI landing pad 上插 `BRK`；
  - `source/generic_pid_guard/Makefile` 为 `< 5.11` 补齐 `-fno-stack-protector`，消除 `5.10` 对 `__stack_chk_guard` 的额外未导出依赖；
  - `tools/check_cfi_sites.py` 新增门禁断言：确保所有 fork 产物在 `spoof_prop` / `bl_hide` / `proc_view` 函数内零未保护的 `__cfi_slowpath` / `brk #0x8228`。

## 修复：PID 隐藏（`generic_pid_guard`）5.10 `kretprobe` 崩溃策略与防重启循环守卫

- **恢复全 KMI `auto` 优先 `fp` 策略**：Vivo `5.10.246` 真机日志（`susfs_allinone-log-17564.txt`）证实，同机 `susfs_guard_lkm` 的 `sys_call_table` FP Hook 稳定运行，而 `generic_pid_guard` 走 `kretprobe` 反而秒崩。因此撤回「`5.10/5.15` `auto` 强制切 `kretprobe`」的改动，恢复全 8 套 KMI 在 `backend_mode=auto` 下优先 `fp`、不兼容时自动回退 `kretprobe`（显式 `fp` / `kretprobe` 仍按用户设置执行）。
- **独立防崩溃循环守卫**：`pid_guard.sh` 在 `insmod` 前写入 `state/pid_guard.loading`（记录当前 `boot_id`），仅在开机到达 `boot-completed.sh` / `service.sh` 或手动重载（`ctl.sh pid_guard_reload`）存活观察后清除；若下次启动发现遗留旧 `boot_id`，自动写入 `state/pid_guard.paused` 并跳过自动加载（在 WebUI 手动重载或关闭后重开可恢复）。
- **崩溃归属与导出完善**：`common.sh` 的 `pstore_crash_suspect()` 纳入 `generic_pid_guard`；`ctl.sh export_log` 追加最多 120 行的 `pstore` 崩溃摘要，便于后续直接定位现场。

## 修复：`LSPosed v2.2.3 (7982)` 管理器与 `/data/adb` 隐藏冲突

- **根因**（从 `LSPosed-v2.2.3-7982-release.zip` `framework.dex` 定位）：`lspd` 通过 Binder 向 `org.lsposed.manager` 传递 `manager.apk` 的 `ParcelFileDescriptor`，管理器在 `handleBindApplication` 阶段（`Lg2.b`）打开 `/proc/self/fd/<fd>` 复制 APK 并调用 `getPackageArchiveInfo()`；当 `sus_path` 隐藏 `/data/adb` 时，内联 VFS 钩子沿 `d_parent` 追溯到 `/data/adb` 并返回 `-ENOENT`，导致 `get manager pkginfo: pkg=null` NPE 闪退。
- **内核层修复（fork LKM 补丁 `0005-sus-path-held-fd-bypass.patch`）**：
  - 在 `sus_path.c` 中新增 `0440` `held_fd_bypass` 参数（默认 `1`）与 `sus_path_caller_holds_inode()` 检查；
  - 仅当调用进程**已经持有该普通文件（`S_ISREG`）精确 inode 的打开 FD** 且目标 inode 本身未被显式加入 `sus_path` 时，才放行其通过 `/proc/self/fd/<fd>` 重开/查询；直接按路径探测 `/data/adb` 及其他进程访问依然返回 `-ENOENT`；
  - 全部 8 套 fork KO 已经固定 digest DDK 镜像重建并纳入 `check_fork_features.py` 门禁。
- **兼容性检查与诊断优化（`compat_check` / `doctor`）**：
  - 修正「已换用 Zygisk Next（`zygisksu`）但残留 `/data/adb/neozygisk` 目录」时误报 NeoZygisk 崩溃告警的问题，改为备注残留目录；
  - 检测到启用 LSPosed 且 `sus_path` 隐藏 `/data/adb` 时：若当前 fork LKM 已启用 `held_fd_bypass` 则确认已兼容；若使用官方 LKM 则提示开启 `use_fork_lkm=1`、或在 KernelSU 超级用户中为 `LSPosed`（`org.lsposed.manager`）关闭「卸载模块」、或移除 `/data/adb`。

- **修复（二轮审计加固）**：
  - `sus_path.c` `sus_path_caller_holds_inode()` 改为 `PF_KTHREAD`/空 `files` 防护 + RCU `files_fdtable()` 无锁扫描，消除内核线程空指针崩溃风险与 2048 次 `fget_raw`/`fput` 计时侧信道；
  - `bl_hide.c` 将 `boot_config_proc_show` 改为可选探针（`bl_bootconfig_ok`），避免缺该符号的 OEM 内核连带禁用 `/proc/cmdline` 隐藏；
  - `proc_view.c` 新增 `pv_str_lock` 自旋锁快照读写 `pv_rel`/`pv_ver`、`pv_uts_entry/return` 改用 `copy_from_kernel_nofault()` 安全读取、`pv_vsig_return` 栈缓冲收敛至 `PV_MAX`；
  - `generic_pid_guard.c` `pg_has_landing_pad()` 改用 `copy_from_kernel_nofault()` 安全读取指令，`pg_arm_kretprobe()` 复位 `kp.flags = 0`；
  - `common.sh` `pstore_fault_context()` 修复 `panic_on_oops=1` 时尾部 `Kernel panic` 遮蔽前一行 `CFI failure` / `Internal error: Oops` 栈顶的问题；
  - `apply.sh` / `load.sh` 手动触发 `pid_guard.sh` 时传递 `PG_MANUAL=1` 并在存活 2 秒后清除 `state/pid_guard.loading`，`ctl.sh` / `boot-completed.sh` / `service.sh` 统一优先尊重合法 `force_kmi`；
  - WebUI `PidTab.vue` 新增 `paused` 状态映射与提示文案，并修复保存后读取到旧 `pid_guard_result` 的横幅刷新顺序。

## 修复：`spoof_uname` 与 `/proc/version` 不一致导致误报「检测到内核版本欺骗 / 伪装内核」

- **根因**：`uname(2)` 被 `SPOOF_UNAME` 改写为目标版本后，`/proc/version`（含尾部构建 `version`）、`/proc/sys/kernel/osrelease` 和 `/proc/sys/kernel/version` 仍可能返回真实内核值（`proc_view` 默认关闭、不会随 `spoof_uname` 自动启用，且此前仅改写 `osrelease` 与 `release` 段、未替换 Android `/proc/version` 最后一个 `)` 后的构建 `version` 段），被 Native Check-Eros 等检测器判定为 `verdict=MISMATCH` /「伪装内核」。
- **内核层修复（fork LKM）**：
  - `proc_view_rewrite.h`：识别标准 Linux/Android banner（保留所有括号内构建者/编译器信息），替换最后一个 `)` 后的 `<uts.version>` 段；
  - `proc_view.c`：`proc_do_uts_string` 改写覆盖 `osrelease` 与 `version` 两个节点；新增 `proc_view_auto_sync`（默认 `1`）与 `susfs_proc_view_sync_uname()`；
  - `susfs_uname_policy.c`：`set_uname` / `init` 自动同步启用或关闭 `proc_view`，还原 `default default` 时关闭 `susfs_uname_enabled` 且不再无谓注册 `newuname` hook。
- **模块与 WebUI 修复**：
  - `apply.sh` 将 `apply_proc_view` 调整至 `8b. 伪装 uname` 之后，在 fork LKM 且 `spoof_uname=1` 时自动同步启用 `proc_view`，官方 LKM 缺少 `proc_view` 时输出明确提示；`spoof_uname=0` 且未伪装时跳过无谓的 `set_uname default default`；
  - `common.sh`：`apply_proc_view` 在 `spoof_uname_version` 为空时清空残留旧值；`restore_real_uname` 同步关闭并清空 `proc_view`；`compat_check` 新增「`spoof_uname=1` 但无/未启用 `proc_view`」告警；
  - WebUI `ConfigTab.vue`：切换 `spoof_uname` 自动联动 `proc_view`，未启用 `use_fork_lkm` 时给出内联提醒。

## 修复（发布前审计收口）

- **补丁可复现性**：重新生成 `0005-sus-path-held-fd-bypass.patch` 并同步 `0004-fork-features.patch`，通过正/反向 `patch --dry-run` 与全目录往返字节一致校验。
- **`proc_view` 状态机与栈帧收敛**：`proc_view.c` 新增 `pv_synced` 避免外部 `set_uname default default` 还原被 `pv_explicit` 锁死，回调局部缓冲收敛至 `PV_RW_ARG` 并经 DDK 重建全部 8 套 fork KO。
- **脚本与边界一致性**：`common.sh` `apply_proc_view()` 将 `default` 归一化为空、长度上限对齐内核 `utsname` 64 字符并在目标一致时跳过重复重载；`pstore_fault_context()` 剥离 NUL 字节并向上回溯 12 行保留 `5.10/5.15` LLVM CFI 头；`ctl.sh switches_apply` 在 fork LKM + `spoof_uname=1` 下同步维持 `proc_view=1`；`load.sh` 早退分支优先尊重 `force_kmi`。
- **WebUI 与门禁加固**：`PidTab.vue` 保存并重载成功后若后置状态刷新失败不再误报保存失败；`check_cfi_sites.py` 扩展 `sus_path_caller_holds_inode` / `susfs_uname_` 函数覆盖并清理临时目录；`.gitignore` 新增 `build/`。

## 优化：模块日志与 WebUI 日志页

- **去 `<NUL>` 污染与防膨胀**：`common.sh` 新增 `log_read_clean`、`log_trim_file`（PID 隔离临时文件 + 仅在超限或含 `<NUL>` 时重写）、`stats_log`（带时间戳、32 KB 上限）与 `log_boot_tag`；修复掉电/panic 残留 `<NUL>` 字节导致导出日志变成二进制文件或 `grep` 失效的问题。
- **结构化头部、耗时与降噪**：`load.sh` / `apply.sh` 头部增加 `[v版本 | boot=短ID | boot/manual]`，尾部输出结构化耗时汇总；`apply.sh` 折叠重复的「已存在」与「无命中跳过」噪声；`pid_guard.sh`、`post-fs-data.sh`、`service.sh`、`boot-completed.sh` 补齐时间戳。
- **读取、导出与清理增强**：`ctl.sh log` 支持 `load` / `apply` / `crash` / `stats` 分区；`export_log` 保证零 `<NUL>`、附带 `crash_dmesg.txt` 与 `stats.log`，刚清理日志后自动回退附带 `.1` 备份；`loadstatus` 兼容含 `<NUL>` 的日志；`clear_log` / `clear_logs` 同步轮转/清理 `stats.log`。
- **WebUI 日志页升级**：`LogTab.vue` 新增分区切换与告警计数角标、「全部级别 / 告警与错误」筛选、关键词搜索、独立滚动视口（底部按钮常驻可见）、语义行着色、「到底部」与「复制」（兼容老 WebView 回退）。

## 优化：应用选择器、后台看护与升级迁移加固

- **应用选择器三阶段渐进加载**：`AppListHelper2.java`（已重编 `bin/applist.dex`）新增 `--names` 与 `--icons <pkg...>` 模式（优先 WebP 压缩、回收 `Bitmap` 并关闭 `AssetManager`）；`AppPicker.vue` 先秒出包名列表、再异步补应用名、最后按可见批次（16 个/批）补图标且仅在请求异常或条目缺失时重试一次；空结果不再锁死缓存、勾选不触发全量重排、兼容含连字符的合法包名；`pm list packages -s/-3` 均失败时不误标系统应用。
- **后台看护生命周期加固**：`common.sh` 看护进程改为 `pid:ticks` + `cmdline` 身份校验（先剥离 `comm` 防含空格错位），`sleep & wait` 响应 `TERM/INT` 并在模块禁用、暂停、关闭 `auto_load` 或改回 `0` 时自动退出；`uninstall.sh` 卸载时主动调用 `stop_lkm_watchdog`。
- **升级迁移与启动诊断**：`customize.sh` 预建 `config/`，核心用户配置迁移失败立即中止升级，保留 `state/last_version`（正确记录升级前版本）、`crash_ack` 与 `server_token`（`0600`）；`boot-completed.sh` 与 `service.sh` 统一记录 `pid_guard.sh` 非零退出码、执行 `dmesg_crash_capture`（补齐 `CFI failure` 抓取）并对齐升级清理与后台统计上报（由 `stats_log` 独占写入）；`report_install`/`report_failure` 记录 `curl` 退出码并在启动期延长一次联网重试等待；`pid_guard.sh` `count_matched()` 改用 `/proc/uptime` + `boot_id` 单调缓存并移除快速路径重复状态写入；`load.sh` 在 `kptr_restrict` / 全零 `kallsyms` 回退分支补充 APatch `apd insmod`。

## 修复：全栈复核与 CI 门禁

- 修复 `tools/test_loader_fallback.sh` 静态断言与 `load.sh` 回退循环不一致、`tools/test_customize_manager.sh` 测试环境隔离、`tools/test_fork_guard.sh` 硬编码 WSL 路径与退出码校验。
- WebUI `LogTab.vue` 修复健康冷启动 `[i]` 行、缩进说明行、`失败=0` 与升级横幅被误标为红色告警/错误的问题，仅真实失败项计入计数。
- 补齐 6 个模块脚本末尾换行符（LF）。

## 已知限制

- `kretprobe` 回退模式会带来较明显的 `getppid()` 计时开销，仅建议在 `fp` 不兼容的内核上手动使用。
- 除小米 15 Ultra（`android15-6.6`）外，其余 KMI 尚未逐一真机实测。
