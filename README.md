<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/banner-light.svg">
    <img alt="LKM SUSFS Manager" src="docs/assets/banner-dark.svg" width="760">
  </picture>
</p>

<p align="center">
  <a href="README.en.md">English</a> · 中文<br>
  <b>多管理器 SUSFS LKM 自动匹配、加载、隐藏规则与 WebUI 管理器</b>
</p>

<p align="center">
  <img alt="License" src="https://img.shields.io/badge/license-GPL--3.0-blue.svg">
  <img alt="LKM" src="https://img.shields.io/badge/LKM-GPL--2.0-teal.svg">
  <img alt="Component" src="https://img.shields.io/badge/component-AGPL--3.0-orange.svg">
  <img alt="Arch" src="https://img.shields.io/badge/arch-arm64-lightgrey.svg">
  <img alt="KMI" src="https://img.shields.io/badge/KMI-8%20targets-green.svg">
  <img alt="Managers" src="https://img.shields.io/badge/managers-KernelSU%20%7C%20Magisk%20%7C%20APatch-blueviolet.svg">
  <img alt="Release" src="https://img.shields.io/github/v/release/DawnyFY/lkm-susfs-manager?color=brightgreen">
</p>

---

一个**多管理器**的 SUSFS LKM 管理器：自动匹配 KMI → 加载 SUSFS LKM → 下发规则 → 状态写回模块描述，附带中文/英文 MIUIX WebUI。

1.2.7 起除上游 SUSFS LKM 外，还自带一个**自研内核模块** Probe PID Guard（`generic_pid_guard`，GPL-2.0，源码在 `source/generic_pid_guard/`），基于 `sys_call_table` FP Hook（不兼容时自动回退 `kretprobe`），打包全 8 套精确 KMI，按 UID/comm 伪装 `getppid`。

**1.3.3 起**另外提供一套本项目维护的 **fork SUSFS LKM**（基于上游 `v2.4.0-r9`，8 个 KMI 全带，源码在 `source/upstream-lkm/`），
新增内核侧 **BL 视图隐藏**（`kernel_bl_hide`）、**属性区重写**（`spoof_prop`）、**内核版本视图同步**（`proc_view`，与 `spoof_uname` 自动同步）以及 **LSPosed v2.x held-FD 兼容放行**（`held_fd_bypass`）。默认仍用上游官方 LKM，
在配置页勾选「优先使用 fork LKM」后才切换。

不再只适用于 KernelSU 系：

- **KernelSU 系列**：官方 KernelSU / SukiSU / ReSukiSU / BakaSU / KernelSU Next
- **Magisk**：按 late_start 阶段应用规则
- **APatch / KernelPatch**：实验性支持，默认拒绝外挂 LKM，需显式放行

> **实验性项目。** KSU 系已做真机冷/热启动验证；Magisk 仅代码适配；APatch 已在小米 11U 上完成**基本验证**（`apd module install` 安装成功、管理器识别、完整性 57/57、无 SUSFS 后端时安全跳过），**规则下发需有 SUSFS 后端**、开机全链路与多机型差异未验收。刷机与 root 有风险，请自行评估恢复手段。

## 支持矩阵

| 管理器 | 适配 | 验证状态 | 开机阶段 |
|---|---|---|---|
| KernelSU 官方 / SukiSU / ReSukiSU / BakaSU / KernelSU Next | 完整 | SukiSU 实机冷/热启动验证；其余代码兼容，未逐一实机 | post-fs-data → boot-completed |
| Magisk | 完整 | 代码适配，未做真机冷启动 | post-fs-data → service |
| APatch / KernelPatch | **实验性** | 小米 11U **基本验证**：`apd module install` 安装 + 管理器识别 + 完整性 57/57 + 无后端时安全跳过（`skipped`）；规则下发/开机链路未验收；另有 QEMU GKI | post-fs-data → boot-completed，默认拒绝 LKM |

## 快速开始

1. 从 [Releases](https://github.com/DawnyFY/lkm-susfs-manager/releases) 下载 `susfs_allinone-<version>.zip`；
2. 按管理器安装：
   - [KernelSU 系列安装](docs/INSTALL.md#kernelsu-系列)
   - [Magisk 安装](docs/INSTALL.md#magisk)
   - [APatch 安装（实验性）](docs/INSTALL.md#apatch)
3. 重启，或执行模块 Action 手动加载；
4. 打开 WebUI 查看状态与规则。

## 功能亮点

- **8 个 KMI 自动匹配**（android12-5.10 ～ android17-6.18）；无 Android tag 的 5.15 支持按 SDK 自动消歧。
- **多管理器开机阶段**：KSU 系 / APatch 走 `boot-completed`，Magisk 走 `service`；boot-completed 会检查 LKM 状态，未加载时补一次（不显式判断 late-load）。
- **APatch 检测与安全策略**：识别 `/data/adb/ap` / `apd`，默认不自动外挂 LKM，需显式放行。
- **KernelPatch 运行时探测**：读 dmesg banner；不可读显示 `unknown`，不误报。
- **启动守卫 / pstore 崩溃暂停 / 半加载保护**：避免错误 LKM 导致反复 bootloop。
- **规则与隐藏**：`sus_path`、`sus_mount`、`try_umount`、`hide_modules`、AVC 伪装、扩展隐藏项。
- **WebUI**：状态 / 配置 / PID 隐藏 / 日志 / 关于；APatch 环境额外显示 APatch 卡片。
- **三套主题与独立导航栏**（1.2.8+ / 1.3.5+）：冷蓝圆角（默认）/ 暖灰极简 / 元旦红金限定（1.3.5+，默认隐藏，12 月 31 日–1 月 3 日开放并弹窗询问是否切换，支持 `?theme=newyear` 预览），导航栏位置（底部 / 顶部）独立可调且不随主题跳动，在关于页切换，选择存本地。
- **应用隐藏与全屏选择器**（1.3.4+）：`hidden_apps`、`priority_uid_filter` 与三阶段渐进加载 `AppPicker`（搜索、已选置顶、按批次 WebP 图标加载）。
- **保存提速与日志页重构**（1.3.4+ / 1.3.5+）：单次 `save_apply` + 无变化快速路径；日志页支持 `load`/`apply`/`crash`/`stats` 分区切换、告警/错误筛选、关键词搜索与零 NUL 导出。
- **前端技术栈**（1.2.8+）：Vite + Vue 3 + TypeScript 构建，Vitest 单测；产物打成 IIFE 经典脚本（不用 ESM），兼容 `ksu://` 加载方式；多语言改为 JSON 词典 + `template.json`，社区可直接提交翻译。
- **Probe PID Guard（Beta，可选）**：自研 `generic_pid_guard` LKM，`sys_call_table` FP Hook（O(1) 快速拒绝、不兼容自动回退 `kretprobe`，支持 `auto`/`fp`/`kretprobe` 切换），按 UID 范围 / comm 前缀伪装 `getppid`；随包全 **8 套精确 KMI**，具备跨启动崩溃熔断守卫；默认关闭、需要时在「PID 隐藏」页开启；装载后自动写入 `/proc/susfs_hide_modules`，与 `kernelsu` 同级隐藏。
- **「PID 隐藏」一级页**：状态卡（含已启用 / 内核模块 / 内核可见 / 隐藏列表 / 最近结果 / Hook 后端 / 目标 comm）+ Hook 模式选择 + 独立保存；改参数即时 `rmmod`+`insmod`，关闭立即卸载。
- **fork LKM（1.3.3+，可选）**：基于上游 `v2.4.0-r9`，8 个 KMI 全带，符号清单随产物重算；与官方 LKM 二选一，切换后下次加载生效。
- **BL 视图隐藏（`kernel_bl_hide`，实验性）**：改写 `/proc/cmdline`、`/proc/bootconfig` 与 `/proc/device-tree` 的落盘前视图，
  让 `flash.locked` / `verifiedbootstate` / `vbmeta.device_state` 呈现预期值；**仅影响这些文件视图，不是硬件证明**。
- **属性区重写（`spoof_prop`，实验性）**：按页缓存重写 `ro.boot.*`、`partition.*.verified`，不推进 serial，与 BL 隐藏互补。
- **`proc_view` 内核视图同步（1.3.4+ / 1.3.5+，fork LKM）**：同步 `/proc/version`、`/proc/sys/kernel/osrelease`、`/proc/sys/kernel/version` 与 `spoof_uname`，消除版本不一致检测。
- **LSPosed v2.x 兼容放行（1.3.5+，fork LKM）**：`held_fd_bypass` 仅放行调用进程已持有打开 FD 且未被显式隐藏的普通文件，保持 `/data/adb` 路径探测仍为 `-ENOENT`。

## APatch（实验性）

APatch/KernelPatch 下默认**不自动加载** SUSFS LKM；需要外挂时，先确认内核没有内置 SUSFS，再执行 `ctl.sh allow_lkm` 或 WebUI 放行。QEMU 已验证模块路径 14/14，但真机安装、ABI、WebUI 卡片均未验收。

详见 [APatch 实验性支持](docs/APATCH.md)。

## 自研内核模块（1.2.7+）

模块现在包含两个内核侧组件，来源不同，请分开看待：

| 组件 | 来源 | 许可证 | 说明 |
|---|---|---|---|
| `lib/susfs_guard_lkm-*.ko`、`bin/susfs_insmod` | 上游 inforcqb/susfs4ksu-lkm | GPL-2.0 | 未修改，sha256 与上游 Release 一致 |
| `lib/pid_guard/<kmi>/generic_pid_guard.ko` | **本项目自研** | GPL-2.0 | 源码随仓库分发：`source/generic_pid_guard/` |
| `lib/fork/susfs_guard_lkm-*.ko` | **本项目维护的 fork**（基于上游 v2.4.0-r9 + 本项目补丁） | GPL-2.0 | 源码与补丁：`source/upstream-lkm/`；默认不启用（`use_fork_lkm=0`） |

Probe PID Guard 是本项目自行编写并编译的：默认使用 `sys_call_table` FP Hook（O(1) 快速拒绝、不兼容时自动回退 `kretprobe __arm64_sys_getppid`），命中目标后改写返回值；随包全 **8 套精确 KMI**，并带跨启动崩溃熔断守卫（`pid_guard.loading` / `pid_guard.paused`）。
参数在 insmod 时传入（`target_uids` / `target_comms` / `exclude_comms` / `backend_mode=auto|fp|kretprobe`），
sysfs 侧权限为 `0440`，只有 root 可读。它是可选组件，1.2.8 起默认关闭；开启后开机自动加载，关闭即卸载。

```
source/generic_pid_guard/
├── generic_pid_guard.c     # 唯一源文件
├── generic_pid_guard.lds
├── Makefile
├── build_one.sh            # 在 DDK 容器里编单个 KMI
├── build_inside.sh
└── README.md               # KMI 表、编译命令、产物 sha256
```

## 构建前端

WebUI 源码在 `webui/`，构建产物落在 `module/webroot/`（已随仓库提交，用户不需要 node）：

```sh
sh tools/build_webui.sh          # npm ci（首次）+ 类型检查 + vite build + 写源码指纹
```

`module/webroot/.build.json` 记录源码指纹；`tools/check_zip.py` 会复算比对，
改了 `webui/src` 却忘记重建时门禁直接失败。

## 安全

- 不要重复加载 LKM，不要执行 `rmmod susfs_guard_lkm`；
- 不要同时启用两个会加载 SUSFS 的模块；
- APatch 放行可能导致 bootloop，只在测试设备尝试；
- 出问题先禁用模块并保留 `load.log` / `apply.log`。

完整安全与免责条款见 [安全与免责](docs/SAFETY.md)。

## 文档

| 文档 | 内容 |
|---|---|
| [安装与卸载](docs/INSTALL.md) | KSU / Magisk / APatch 安装、升级、回滚 |
| [APatch 实验性支持](docs/APATCH.md) | 已验证/未验证范围、放行步骤、风险 |
| [KMI 匹配](docs/KMI.md) | KMI 表（含社区分布与未覆盖内核）、dirty 内核、强制指定、排错 |
| [配置与 WebUI](docs/CONFIG.md) | `config.ini`、规则文件、WebUI 页面 |
| [常见问题](docs/FAQ.md) | 加载失败、APatch 卡片、Magisk、Zygisk |
| [验证记录与限制](docs/VERIFICATION.md) | 真机/QEMU/离线记录、已知限制 |
| [安全与免责](docs/SAFETY.md) | 安全规则、禁止操作、免责声明 |
| [上游关系与许可](docs/UPSTREAM.md) | 第三方组件、版本、许可证、致谢 |
| [反馈与支持](docs/SUPPORT.md) | 反馈渠道、最小信息、日志要求 |

## 验证与限制（摘要）

- KSU 系真机冷启动（1.3.5，小米 15 Ultra / `android15-6.6`）：fork LKM（基于 `v2.4.0-r9`）加载 `resolved 147/147`、
  `integrity=ok`、`apply rc=0`、23 条规则生效，`pid_guard` FP Hook 装载并隐藏，`kernel_bl_hide` 与 `prop_spoof` 均启用。
- QEMU GKI：8 个 KMI 各 16 项 guest 断言全 PASS（证据 `docs/qemu-matrix-134/`）；PID Guard 6.1/6.6/6.12/6.18 在 PAC+BTI 下全 PASS（`tools/qemu/pid_guard/`）；模块级 APatch 路径 14/14 PASS。
- 离线与 CI：Shell 单测 **87/87 PASS**、Python 单测 **20/20 OK**、C 宿主测试 **2/2 PASS**、WebUI Vitest **22 文件 195 项 PASS**、发布门禁 **10/10 OK**。
- KMI 覆盖：8 个 KMI 中仅 `android15-6.6` 做过真机冷启动验证；其余 7 套只做编译 + QEMU/离线。
- 社区分布（匿名统计，2026-11-25：437 次安装 / 135 种内核串）：**91% 的安装落在已打包的 8 个 KMI 内**，
  其余 22 种内核串（35 次）匹配不到，其中 4 种是 4.x/5.4 旧内核（不支持）。
  逐项清单与处理方式见 [KMI 匹配 · 未覆盖内核](docs/KMI.md#未覆盖内核社区实测分布2026-11-25)。
- 未验证：Magisk 真机冷启动、APatch 真机全链路、其余 7 个 KMI。
- PID Guard：真机仅 6.6.77 验证装载 / 隐藏 / 参数即时重载 / 关闭卸载；其余 7 套 KMI 尚未真机验收（6.1/6.6/6.12/6.18 已做 QEMU PAC+BTI 验证）。
- 版本号说明：1.3.3 是 fork LKM 的首个发布版；此前 1.3.4-dev 仅是开发线，从未发布。
- `sus_path` 目录重建：1.2.7 起普通规则也按 inode 比对，下次 apply 会撤销旧规则并按新 inode 重加；即时恢复仍需内核事件钩子（原型未合并）。
- 默认隐藏 `/data/adb`：NeoZygisk 用户必须删除该行；模块/SUSFS 不支持从已隐藏父目录中排除子目录（外部反馈的 zygote 循环风险）。

详见 [验证记录与限制](docs/VERIFICATION.md)。

## 反馈

- Bug：[提交问题](https://github.com/DawnyFY/lkm-susfs-manager/issues/new?template=bug_report.yml)
- 功能建议：[Feature request](https://github.com/DawnyFY/lkm-susfs-manager/issues/new?template=feature_request.yml)
- 使用经验：[Discussions](https://github.com/DawnyFY/lkm-susfs-manager/discussions)
- 安全漏洞：见 `SECURITY.md`，请勿公开开 issue
- 上游 `.ko` / `ksu_susfs` 问题：优先找上游仓库

提交前请附 `load.log`、`apply.log`、`ctl.sh status`；APatch 反馈另附 KernelPatch 版本与 `allow_lkm` 状态。

## 许可证（1.3.1 起为分层许可）

本发行包采用**分层许可**，各部分保持各自许可证，整体属聚合分发：

| 部分 | 许可证 | 全文 |
|---|---|---|
| 本项目自有代码：脚本 / 安装器 / WebUI / tools | **GPL-3.0-only** | `LICENSE` |
| 自研内核模块 `generic_pid_guard.ko` | GPL-2.0-only（受内核许可约束） | `LICENSE-GPL-2.0` |
| 上游内核模块 `susfs_guard_lkm-*.ko`、`bin/susfs_insmod` | GPL-2.0（inforcqb / simonpunk） | `LICENSE-GPL-2.0` |
| 上游用户态工具 `bin/ksu_susfs_good` | AGPL-3.0（sidex15） | `LICENSE-AGPL-3.0` |

**为什么内核模块不跟随 GPLv3**：内核模块属于 Linux 内核（GPL-2.0-only）的衍生作品，
必须与内核许可兼容；GPLv2-only 与 GPLv3 不兼容。因此本项目不对 `.ko` 再许可，
也不以 GPLv3 名义分发它们。

版权与许可证归原作者所有，详见 `NOTICE`、[上游关系与许可](docs/UPSTREAM.md)、`provenance.json`。

---

**如果你不完全理解风险，请不要安装。**
