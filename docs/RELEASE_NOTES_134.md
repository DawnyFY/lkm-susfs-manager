# LKM SUSFS管理器 v1.3.4

> 产物 44,994,889 B / `c17d90b19d8a2395b6b20a5a37e5d4906138c9ec564bd68f8ea26e07a2bdc2a8` / manifest `d777c84b…`（69 文件）

1.3.4 修五类问题：**与另一套 SUSFS LKM 共存导致的无限重启**、**「保存并应用」慢**、
**功能不受支持被误报成规则失败**、**加载失败看不出原因**，以及**首页「加载并应用」后一直显示待应用**。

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
||---|---|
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

## 新：应用 UID 检测阻断、外部存储目录隐藏与全屏应用选择器

- 新增 `priority_uid_filter`（依赖 v2.4.0-r8 `/proc/susfs_priority_uid`）：对所选应用的 UID 调用 `getpriority/setpriority/ioprio_get/ioprio_set` 返回 `-EINVAL`。
- 新增 `hidden_apps`：通过 SUSFS `sus_path` 隐藏所选应用在 `/sdcard/Android/{data,obb,media}` 与 `/data/media/0/Android/{data,obb,media}` 下的目录（保护用户既有 `sus_path*.txt` 规则）。
- 新增全屏 `AppPicker` 应用选择器：支持应用图标/标签/包名搜索、一键清空、显示系统应用切换（未开时仍保留已选系统应用）、已选置顶与分批渐进渲染。

## 改进：PID 隐藏（`generic_pid_guard`）升级为 `sys_call_table` FP Hook

- 独立版 `generic_pid_guard.ko` 从 `kretprobe __arm64_sys_getppid` 升级为 **`sys_call_table[__NR_getppid]` 函数指针替换 + O(1) 快速拒绝路径**（`uid_min/uid_max` + 128 位 `comm[0]` 位图，零运行时 `strlen` 与 `kretprobe` 跳板），兼容 64 位与 AArch32 compat 槽位，不可用时自动回退 `kretprobe`。
- 6 套 KO（`5.10 / 5.15 / 6.1 / 6.6 / 6.12 / 6.18`）均经固定 digest DDK 镜像重建，全部未定义符号来自 `Module.symvers`，继续支持 `ksud insmod` / 系统 `insmod` 独立加载；新增 `0440` `backend` 参数（`idle` / `fp` / `kretprobe`）。
- 15U 真机 20 万次计时实测：`getppid()/getpid()` 从 `3.54×`（`+1,300 ns`）降至 **`1.13×`（`+65~69 ns`，开销降 95%）**。
- 修复 PID 隐藏开机自动应用缺口：`load.sh` 内核已就绪分支补调、`pid_guard.sh` 先落盘 `ok` 状态再扫 `/proc`（单次 `grep + awk` 将统计耗时压至 `<1s`）、`boot-completed.sh` / `service.sh` 独立兜底。

## 其他

- 保存/应用深度提速：`strip_comment`、`is_detection_app_path`、`cfg_ensure_missing_keys`、`cfg_preserve_stats`、`set_bundle` 切段与同步改用零 fork 纯 shell 实现，同次 boot 支持安全命中快速路径，`save_apply` 直接返回实时内核开关状态免去前端二次 `status`。
- WebUI 体验优化与修复：修复 `prop-live` 状态行错位、长路径横向溢出、配置脏态提示与底部固定保存栏、顶栏状态呼吸点与执行中进度条、`reset_defaults` / `watchdog_minutes` / `doctor` / `compat` 等老功能专项维护。
- 配置备份的历史快照以前只存 `config.ini` + `sus_path.txt`，现在覆盖全部 10 个配置文件（含 `prop_spoof.conf`），
  一次误写把规则文件清空后仍可完整恢复。
- QEMU 矩阵（8 个 KMI × 16 项断言）与真机 6.6 加载验证见 `docs/qemu-matrix-134/`。

## 已知限制

- 除 6.6 外 7 个 KMI 只有 QEMU 证据，没有真机加载记录。
- `kernel_bl_hide` / `prop_spoof` 只在 fork LKM 上可用；官方 LKM 下会明确提示「不可用」并跳过。
