# LKM SUSFS管理器 v1.3.4

> 产物 45,452,418 B / `8543ef4edb2c429c9fd94687f004069944925cd81a2bbe9db39ce8c336c91fe9` / manifest `14824ec2…`（71 文件）

1.3.4 包含多项核心修复与能力升级：修掉与另一套 SUSFS LKM 共存重启、「保存并应用」慢、功能不受支持被误报成规则失败、加载 `EACCES(13)` 无诊断证据及描述停在「等待应用规则」等问题；新增 fork LKM 的 `proc_view` 视图层、应用 UID 检测阻断（`priority_uid_filter`）、外部存储目录隐藏（`hidden_apps`）与全屏应用选择器；独立版 `generic_pid_guard` 升级为 `sys_call_table` FP Hook（零 kretprobe 开销）并补齐开机自动应用；同步完成保存/应用深度提速与 WebUI 修复。

## 修：功能不受支持被当成「规则下发失败」

线上 1.3.3 的失败日志显示，多台设备反复出现：

```
[!] 当前内核模块未提供 kernel_bl_hide；请求未生效
[!] 当前内核模块未提供 prop_spoof；请求未生效
[!] 本次有 2 条规则下发失败
```

实际情况是：用户打开了这两个开关，但跑的是**官方 LKM**（不提供这两个参数）。
功能未启用 ≠ 规则下发失败，但它被计入失败数，把 apply 判成 `partial` 并上报失败日志。

现在这两个开关在参数缺失时返回「不支持」而不是「失败」：
- 提示改为「需要 fork LKM（当前 LKM 无该参数），已跳过——不算失败」；
- 不计入 `apply_fails`，apply 保持 `success`；
- 汇总行改为「有 N 项功能在当前 LKM 上不可用，已跳过；不计入失败」。

## 修：「保存并应用」耗时过长

实测设备侧每个动作都不慢（`set_bundle` 0.5 s / `apply` 1.7 s / `status` 1.0 s），
但前端要发 **3 次** `ksu.exec`，每次都有固定开销，叠加后接近半分钟。

- `ctl.sh` 新增 `save_apply`：一次调用完成「写配置 → apply → 返回摘要」，前端往返 3 → 1；
- `apply.sh` 增加无变化快速路径：配置指纹未变、SUSFS 接口仍在、内核规则数未减少时跳过整轮重建
  （`replace_rules=2` 整表清空永不跳过）；实测快速路径下 `save_apply` 约 0.7–2.1 s；
- 保存后不再额外跑一次完整 `status`，直接用 apply 摘要里的规则数更新界面。

## 修：`replace_rules` 被当成布尔

`replace_rules` 是三值枚举（0 只追加 / 1 只撤本模块 / 2 整表清空），1.3.3 的值域校验只允许 0/1，
导致选了「整表清空」后**任何保存都被拒**（`replace_rules must be 0 or 1`）。已按 0/1/2 校验。

## 修：配置行等号带空格时开关「自己关回去」

`use_fork_lkm = 1`（等号两侧有空格）这类行：前端读不到 → 回退默认值 → 界面显示「关」；
写回时又匹配不到 → 追加重复键。现在前后端都容忍空格，并在写回时规范化为 `key=value`。

## 修：和另一套 SUSFS LKM 共存时直接拒绝加载（issue #12）

有用户刷了别的 SUSFS LKM 模块后再装本模块，重启后 10 秒左右自动重启、无限循环。
日志里其实已经打印了「内核里已有相关模块」，但那句只是**提示、不阻断**，我们照样 `init_module`——
两套 SUSFS 钩子同时挂在同一个内核上，直接 panic。

现在把判定拆开：

- `kernelsu` / `ksu` / `kpatch` / `apatch` / `generic_pid_guard` 是管理器或补丁本体，**照常共存**，不拦；
- 只有名字以 `susfs` 开头、且不是本模块的 `susfs_guard_lkm` 才算硬冲突；
- 命中即 `pause_autoload` + 拒绝加载，并打印两条出路：停用另一个模块（推荐），或
  显式设置 `coexist_force_load=1` 承担风险。

## 修：加载失败 `EACCES(13)` 只说一句「权限不足」

内核拒绝加载模块时只给了 errno 解释，看不出到底是哪条策略。现在会直接读出：

- `modules_disabled`、`lockdown`、`CONFIG_MODULE_SIG_FORCE` 的真实值；
- SELinux 状态与内核日志里最近的 `avc: denied` / `module verification failed` 行；
- 并自动改用管理器侧通道重试：KernelSU 的 `ksud insmod`、APatch 的 `apd insmod`（jailbreak 模式）。

策略类拒绝（签名强制 / lockdown / modules_disabled）说明 LKM 路线在该内核上不可行，不是模块问题。

## 修：快速路径让描述停在「等待应用规则」（issue #13）

1.3.4 新增的快速路径在 `set_description` 之前就 `exit 0`，而 `load.sh` 在「LKM 已就绪、跳过加载」时
会把模块描述写成「… 等待应用规则」——于是首页点「加载并应用」后，管理器里一直显示待应用。

现在快速路径会：读取上次持久化的 `state/.kmi` 与 `state/.version`（快速路径早于 KMI 赋值，不能直接用变量）、
重新统计规则数、并把描述写回「✅ 运行中 | N 条规则 | KMI | 版本」。

## 新：fork LKM 的 proc_view 层（默认关闭）

SUSFS 的 `spoof_uname` 只改写 `uname(2)` 的返回缓冲，全局 utsname 没动，所以 `uname -r` 是假值、
`/proc/version` 仍是真值——这种「两套读数不一致」本身就是特征。fork LKM 现在多一层 `proc_view`，
把这些文件视图也改写：

| 文件 | 钩子 |
|---|---|
| `/proc/version` | `version_proc_show`（release 段替换，编译器信息与构建时间原样保留） |
| `/proc/sys/kernel/osrelease` | `proc_do_uts_string`（整行替换） |
| `/proc/version_signature` | 该内核存在时才挂；不存在则自动跳过 |

开关是 sysfs 参数 `proc_view`（默认 0），目标值由 `proc_view_release` / `proc_view_version` 提供，
`proc_view_status` 报告每个视图是否真的挂上（`version=1 osrelease=1 version_signature=0`）。

只改读侧输出缓冲，**不改全局 utsname**：调度、ABI、模块校验都不受影响，也不会和本模块
「用 /proc/version 取真实内核」的逻辑打架。

已知边界：

- `proc_view_version` 在 Android GKI 上通常不生效——那里的第一个括号组是编译器信息（含 `@`/`clang`），
  按设计跳过，替换成假版本号只会更假；
- 即便这三个文件都改了，检测方仍可从 `/sys/kernel/notes`、模块列表等交叉判断，
  目标是**读数一致**，不是不可检测。

## 同步上游 LKM 至 `v2.4.0-r9` 并重编 8 套 fork KO

- 官方 `lib/susfs_guard_lkm-*.ko`（8 个 KMI）与 `source/upstream-lkm/` 源码基线同步至上游 `inforcqb/susfs4ksu-for-lkm` **`v2.4.0-r9`**（commit `a1c23f8`，`susfs_insmod` 哈希未变）。
- 本地 4 份补丁（`0001..0004`）已干净变基到 `v2.4.0-r9`（`--fuzz=0` 零偏移），并经固定 digest DDK 镜像重建 8 套 fork KO、重算 8 份 `lib/symbols/*.symbols`。
- 纳入上游 `v2.4.0-r9` 全部修复：
  - **`#270` (`619f297`)**：`hk_inline` 通过 `stop_machine` break-before-make 清除 BTI guard 位，修复 `uname` 伪装触发的 BTI panic/重启循环；
  - **`#272` (`a1c23f8`)**：`susfs_q_name_has()` / `lsm_hook` 的 `kallsyms_lookup()` 缓冲扩大至 `KSYM_SYMBOL_LEN`，修复 6.1–6.18 内核栈金丝雀被覆写崩溃；
  - **`86a65c9`**：6.18 下通过 `ksu_patch_text` fixmap 写入 `.data..ro_after_init` 中的 `saved_command_line` / `saved_boot_config` 并带回滚；
  - **`75eed1c`**：kprobe 跳过时清除 `PSTATE.BTYPE`，修复 `show_mountinfo` 跳过时的 `Oops - BTI`；6.18 `create_commit=0` 时不再强依赖 `done_path_create`；
  - **`a27476e`**：即使启用 inline lookup/open 面，仍始终挂载 `sus_path` 的名称/元数据 LSM 钩子；
  - **`e006cc5`**：6.18 下改为探测 `show_map` / `show_smap`（替代被 LTO 内联的 `show_map_vma`）；
  - **`417e3b1`**：5.10 BTF 缺失 `file_operations` 时扫描定位 `sel_handle_status_ops.open`；
  - **`f033154` / `d9cb5e1` / `599d7aa` / `af87ccd`**：`create_gate` 传 `LOOKUP_CREATE`（去掉 `LOOKUP_EXCL`）、raw-probe 注销复位后端状态、自隐藏 `/proc/stub_debug` 与 `/proc/stub_selftest`、stub 允许路径 LR 恢复与自检 CFI thunk 兼容。

## 新：应用 UID 检测阻断、外部存储目录隐藏与全屏应用选择器

- 新增 `priority_uid_filter`（依赖 v2.4.0-r8+ `/proc/susfs_priority_uid`，随包 `v2.4.0-r9`）：对所选应用的 UID 调用 `getpriority/setpriority/ioprio_get/ioprio_set` 返回 `-EINVAL`。
- 新增 `hidden_apps`：通过 SUSFS `sus_path` 隐藏所选应用在 `/sdcard/Android/{data,obb,media}` 与 `/data/media/0/Android/{data,obb,media}` 下的目录（保护用户既有 `sus_path*.txt` 规则）。
- 新增全屏 `AppPicker` 应用选择器：支持应用图标/标签/包名搜索、一键清空、显示系统应用切换（未开时仍保留已选系统应用）、已选置顶与分批渐进渲染。

## 改进：PID 隐藏（`generic_pid_guard`）升级为 `sys_call_table` FP Hook

- 独立版 `generic_pid_guard.ko` 从 `kretprobe __arm64_sys_getppid` 升级为 **`sys_call_table[__NR_getppid]` 函数指针替换 + O(1) 快速拒绝路径**（`uid_min/uid_max` + 128 位 `comm[0]` 位图，零运行时 `strlen` 与 `kretprobe` 跳板），兼容 64 位与 AArch32 compat 槽位，不可用时自动回退 `kretprobe`。
- **全 8 套精确 KMI**（`android12-5.10` ～ `android17-6.18`）独立构建：修复此前合并为 6 个短版本号目录导致的 `android13-5.10`（`struct module` `exit` 偏移差 24 B）与 `android14-5.15`（`struct module` 差 64 B、SCS 不一致写 `x18`、`task_struct.cred/comm` 与 `stack_canary` 差 104 B，导致第三方应用大面积崩溃/打不开）ABI 错位；全部 KO 经固定 digest DDK 镜像重建并逐一通过 `Module.symvers`、`struct module` 布局、SCS、`task_struct` 偏移与 CFI 交叉校验，继续支持 `ksud insmod` / 系统 `insmod` 独立加载。
- [pid_guard.sh](module/pid_guard.sh) 按完整 KMI 精确匹配（无参数时复用 `kmi.sh` 的 `select_kmi` 与 SDK 消歧），绝不跨 Android 大版本混用；`customize.sh` 升级清理旧 6 套短版本号目录；[check_module_layout.py](tools/check_module_layout.py) 的 `--zip` 模式现同时校验 8 套 fork KO 与 8 套 `pid_guard` KO（共 16 套）。
- **装载期 ABI 自检、CFI 校验与 `backend_mode` 回退开关**：
  - `generic_pid_guard.c` 新增 `pg_verify_task_layout()`：挂接钩子前以 `copy_from_kernel_nofault` 校验 `current->real_cred == current->cred`、`uid/euid/fsuid == 0`、`comm` 合法 ASCII，不符直接拒绝加载；
  - `gp_arm_fp()` 核对原函数身份（`__arm64_sys_getppid` / `.cfi_jt`），6.1+ kCFI 内核校验 `*(u32*)(old - 4) == *(u32*)(wrapper - 4)`（native 与 compat 均检），5.10/5.15 LLVM CFI 内核确认表项为 `.cfi_jt`，不匹配时自动回退至 `kretprobe`；
  - `gp_wrap_getppid()` / `gp_wrap_compat_getppid()` 对 `orig` 函数指针增加空指针保护（返回 `-ENOSYS`）；
  - 新增 `0440` `backend`（`idle` / `fp` / `kretprobe`）与 `0440` `backend_mode`（`auto` / `fp` / `kretprobe`，默认 `auto`），WebUI「PID 隐藏」页新增「Hook 模式」下拉与「Hook 后端」状态卡，`ctl.sh` 同步返回 `pid_guard_backend`。
- QEMU PID Guard 验证（`-cpu max` 开启 PAC+BTI）：`android14-6.1`、`android15-6.6`、`android16-6.12`、`android17-6.18` 全部通过（`fp` 模式、kCFI 校验、`kretprobe` 模式、卸载恢复与零 fault），另 8/8 二进制完成布局/SCS/偏移/CFI 交叉核对；15U 真机（`android15-6.6`）冷启动与 20 万次计时实测：`getppid()/getpid()` 从 `3.54×`（`+1,300 ns`）降至 **`1.13×`（`+65~69 ns`，开销降 95%）**。
- 修复 PID 隐藏开机自动应用缺口：`load.sh` 内核已就绪分支补调、`pid_guard.sh` 先落盘 `ok` 状态再扫 `/proc`（单次 `grep + awk` 将统计耗时压至 `<1s`）、`boot-completed.sh` / `service.sh` 独立兜底。
- 收紧 PID 隐藏 `target_comms` 通配符策略（内核 `parse_list`、`pid_guard_ctl.sh`、`pid_guard.sh`、`WebUI` 四端一致）：`*` 仅限单个尾部通配，前缀长度 `4–15`、含 `>= 3` 个字母数字，并拒绝 `com`/`org`/`net`/`app`/`android`/`system`/`vendor`/`zygote`/`kworker`/`init`/`binder`/`media`/`thread`/`surface` 等泛用前缀；同步校验倒序/越界 UID 范围。
- **发布前全面审计修复**：
  - `proc_view.c`：修复 `/proc/sys/kernel/osrelease` 在 EOF 读取（`*lenp==0`）时死循环与 `<rel>\n\n` 双换行问题，改为自定义 `param_ops` 自动去尾换行并支持写空清空。
  - `spoof_prop.c`：修正 `prop_spoof.conf` 读取路径漏写 `/modules/` 导致用户覆盖值失效；`prop_record_ok()` 名称上限升至 64 字节（修复 41 字节 `boot_patch` 并防越界读）；修复并发解析竞态、删键残留与日志判断恒真。
  - `apply.sh` / `load.sh` / `ctl.sh` / `common.sh`：禁止跨 boot 走快速路径（修复冷启动漏下发规则）；`save_apply` 补齐 `apply_fails` 与 `clear_boot_guard`；`load_guard_begin` 单次加载仅计 1 次；修复 `prop_targets_set` toybox `sed` 误删字母 `t`、`apply_proc_view` 覆写 `real_uname.txt`、`effect_verified` 误判 `records=-1`、`auto_load=0` 下 PID Guard 开机兜底不可达、`customize.sh` 升级丢失 `force_bl_unlocked`、`hidden_apps` 删除失败留孤儿与陈旧 inode 刷新、`validate_config_file` 单引号校验及 `doctor_scan` 规则同步。
  - `WebUI`：修复顶栏「已关闭」误亮绿灯与内置 SUSFS 误判；`save_apply` 过滤原始协议文本并锚定 `/^saved$/m`；`PidTab` 自动规范化逗号空格、校验三项输入并在重载失败后刷新状态；`Wizard` 回放保留现有配置并修正文案；修复 `StatusTab` `marker` 显示与完整性异常圆点、`AboutTab` 版本文案与外链 `target="_blank"`、`.btn.danger` 优先级与长路径换行。
  - `provenance.json`：GPL-2.0 内核模块 `license_file` 修正指向 `LICENSE-GPL-2.0`。

## 其他

- 保存/应用深度提速：`strip_comment`、`is_detection_app_path`、`cfg_ensure_missing_keys`、`cfg_preserve_stats`、`set_bundle` 切段与同步改用零 fork 纯 shell 实现，同次 boot 支持安全命中快速路径，`save_apply` 直接返回实时内核开关状态免去前端二次 `status`。
- WebUI 体验优化与修复：修复 `prop-live` 状态行错位、长路径横向溢出、配置脏态提示与底部固定保存栏、顶栏状态呼吸点与执行中进度条、`reset_defaults` / `watchdog_minutes` / `doctor` / `compat` 等老功能专项维护；新增圣诞节 WebUI 彩蛋（12 月 24–26 日顶栏副标题旁显示「🎄 圣诞快乐 / 🎄 Merry Christmas」）。
- 配置备份的历史快照以前只存 `config.ini` + `sus_path.txt`，现在覆盖全部 10 个配置文件（含 `prop_spoof.conf`），
  一次误写把规则文件清空后仍可完整恢复。
- QEMU 矩阵（8 个 KMI × 16 项断言）与真机 6.6 加载验证见 `docs/qemu-matrix-134/`；`generic_pid_guard` QEMU 验证脚本位于 `tools/qemu/pid_guard/`。

## 已知限制

- 除 6.6 外 7 个 KMI 没有真机加载记录（fork LKM 全部 8 个 KMI 已通过 QEMU 矩阵；`generic_pid_guard` 的 6.1/6.6/6.12/6.18 已通过 QEMU 验证，全 8 个 KMI 已通过二进制布局/SCS/偏移/CFI 交叉核对）。
- `kernel_bl_hide` / `prop_spoof` 只在 fork LKM 上可用；官方 LKM 下会明确提示「不可用」并跳过。
- `backend_mode=kretprobe` 会带来较明显的 `getppid()` 计时开销，仅建议在 `fp` 不兼容的内核上使用。
