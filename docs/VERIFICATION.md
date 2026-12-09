# 验证记录与已知限制

## 环境

- Xiaomi 15 Ultra（25019PNF3C）
- Android 16 / kernel 6.6.77（`android15-6.6`）
- SukiSU Ultra 4.3.0 / bootloader 未解锁，临时 root

## 真机（KSU 系）

| 项目 | 结果 |
|---|---|
| 1.2.3 冷启动 | LKM 加载；`/proc/susfs_*` 9 个；`integrity=ok`；规则 11 |
| 1.2.3 热重启 | LKM / 规则 / 探测 / integrity 仍正常 |
| 1.2.4 冷启动（r18.9） | 加载 3,101,664 B / 116 symbols；LKM/规则/integrity 正常；LSPosed connected |
| LSPosed | 冷启动未 connected（临时 root / Zygisk 时序）；热重启后 connected、14 modules |
| APatch 卡片 | KSU 环境正确隐藏 |
| 1.2.3-dev 热回归 | `ctl.sh apply` rc=0、`apply_fails=0`，配置未丢 |

## QEMU GKI

- kpimg + SUSFS LKM：加载、隐藏、`add/del` 恢复；
- 模块级 APatch 路径（模拟 `/data/adb/ap`）：
  - 默认自动加载 → 跳过；
  - 手动加载 → 拒绝；
  - `allow_lkm` → 加载 → 规则生效；
  - 基线 / patched 各 14/14 断言。

## 离线

- 各版本按发布时的脚本数统计（见下方分段）；1.2.5 的 kallsyms 零地址回退已验证（1.2.4/r18.9 冷启动已验证）。
- `check_zip` / `check_no_crlf` 通过。

## 1.3.4（打包待发布 · 2026-12-09）

构建：20,539,079 B，sha256 `6d621e1447070483…`，manifest `91baab69…`。离线 **76 通过 / 0 失败 / 3 跳过**、Vitest **174 项**、
门禁 **7/7**；fork LKM 8 套 KMI 全部重编（含 proc_view 层）。

### proc_view 真机验证（小米 15 Ultra / 6.6.77 / KernelSU）

仅开 `proc_view`（不动 uname 伪装）：

```
开启前  uname -r      : 6.6.77-android15-8-gca30f3b4bef6-abogki440974771-4k
        /proc/version : 6.6.77-…（真）
        osrelease     : 6.6.77-…（真）

开启后  uname -r      : 6.6.77-…（未变：这层只改 /proc）
        /proc/version : Linux version 6.6.66-android15-8-gd43086512890-abogki
                        (kleaf@build-host) (Android … clang 18.0.0 …) #1 SMP PREEMPT Mon Sep  1 06:06:55 UTC 2025
        osrelease     : 6.6.66-android15-8-gd43086512890-abogki

关闭后  /proc/version 与 osrelease 完全复原
```

走模块配置链路（`proc_view=1` + `spoof_uname=1` + 目标内核值 → `apply`）：

```
uname -r      : 6.6.66-android15-8-gd43086512890-abogki
/proc/version : 6.6.66-…（release 已替换，编译器信息与构建时间原样）
osrelease     : 6.6.66-…
proc_view_status: enabled=1 version=1 osrelease=1 version_signature=0 missed=0
```

三种读数一致；改回 `proc_view=0` 后全部复原。

两个结论：

- **尾部保留与内核格式无关**：QEMU（`root@…` + Ubuntu clang）与真机（`kleaf@build-host` + Android clang）
  两种形状都只替换 release 段，其余原样——这是把「整行重建」改成「原地 splice」的直接收益。
- `version_signature=0`：该内核没有 `/proc/version_signature`（Android 通用情况），按设计自动跳过，
  不计失败。

### proc_view 产物状态（8/8 已出货）

可加载的构建配方：**必须用与目标内核同源的那棵内核树**（`Module.symvers` 要匹配），而不是 DDK 镜像。

```
5.10 / 5.15 / 6.1 / 6.12 / 6.18 → /root/kb/trees/f-android1x-… 或 x-android1x-…
6.6                            → /root/kb/6.6
构建  make -C <tree> M=<src> ARCH=arm64 LLVM=1 LLVM_IAS=1 \
        CC="clang --target=aarch64-linux-gnu" LD=ld.lld CROSS_COMPILE=aarch64-linux-gnu- modules
     完成后 llvm-strip --strip-debug
```

QEMU 矩阵（每套 36 项断言）：**8/8 PASS，`loader_rc=0`**。

```
android12-5.10  PASS=36 FAIL=0  resolved 123/123
android13-5.10  PASS=36 FAIL=0
android13-5.15  PASS=36 FAIL=0
android14-5.15  PASS=36 FAIL=0
android14-6.1   PASS=36 FAIL=0
android15-6.6   PASS=36 FAIL=0  resolved 125/125
android16-6.12  PASS=36 FAIL=0
android17-6.18  PASS=36 FAIL=0
```

#### android12-5.10 的失败与修复（已闭环）

直接原因是 **KASAN 插桩**，证据来自 `serial.log`，不是猜测：

```
susfs_insmod: undefined symbols: 135
susfs_insmod: resolved 121/135; unresolved 14
susfs_insmod: unresolved names: __asan_load8_noabort __asan_store8_noabort … __kasan_check_read …
[    0.95] susfs_guard_lkm: Unknown symbol __asan_load8_noabort (err -2)
susfs_insmod: init_module failed: errno 2 (ENOENT)
```

`f-android12-5.10` 的 `.config` 是 `CONFIG_KASAN=y`，插桩让模块带上 14 个强符号依赖，
而 `__asan_*` / `__kasan_check_*` 只在 KASAN 内核里存在且不导出给模块。

修复：模块 Makefile 加 `KASAN_SANITIZE := n`（kbuild 支持的按目录关闭开关，见 `scripts/Makefile.lib`）。
重建后 `__asan`/`__kasan` 未定义符号 **0 个**，modpost **零报告**，总未定义 123 个（与旧产物一致），
`resolved 123/123`，`loader_rc=0`。

两条走过的弯路，记在这里避免重犯：

- `KCFLAGS=-fno-sanitize=kernel-address` **无效**：实测符号数与模块体积都没变，因为插桩标志来自
  `CFLAGS_KASAN`，和 `KCFLAGS` 不是同一条通道；
- `KBUILD_MODPOST_WARN=1` **不能当修复用**：它只把 14 个 `ERROR: modpost` 变成 `WARNING`，
  模块照旧生成、照旧在加载时死于同一批符号。5.10 最终版本不需要这个开关。

`KBUILD_MODPOST_WARN=1` 目前只在 6.6/6.12/6.18 使用，原因是 `saved_boot_config` 这类符号没进
`Module.symvers`、但内核实际提供，加载器运行时可解析——6.6 实测 `resolved 125/125; unresolved 0`，
36 项断言全过，属于已验证的宽容而非掩盖。

另：`make -C <tree>` 漏写目标会触发整核编译（十几分钟起步）。

### 其它真机事实### 其它真机事实### 其它真机事实

- 安装新版后把**整个** `config/` 还原（含 `config.ini.default`）会让完整性变成 56/57，
  `load.sh` 的完整性闸门随即拒绝加载（`lkm_source=none`）。正确做法：只还原运行期配置
  （`config.ini`、规则 `*.txt`），随包默认值必须用新包的。已经踩过一次，记在这里。
- 重载 LKM 无需重启：`rmmod susfs_guard_lkm` + `ctl.sh load` 即可，重载后 `rules=17`、`integrity=ok`。

## 1.3.3（已发布 · 2026-12-03）

构建：20,365,913 B，sha256 `efbef380de74fd50c36ebb8ffb765d48dd64357b45f3b908730e841c5423534c`，
manifest `6f838a18…`（68 文件）。离线 **73 通过 / 0 失败 / 3 跳过**、Vitest **19 文件 171 项**、
门禁 **7/7**；QEMU 矩阵 **8 个 KMI × 16 项断言全 PASS**（证据 `docs/qemu-matrix-134/`）。

- **KSU 真机（小米 15 Ultra / 6.6.77）**：fork LKM 加载 `resolved 126/126`、36 个参数、
  `integrity=ok`、`apply rc=0`、规则 16 条、内核侧 `/proc/susfs_path` 27 条。
- **APatch 真机（小米 11 Ultra `8f1005ac` / Android 13 / 5.4.210-qgki / APatch 11289）——基本验证**：
  `apd module install` 安装成功；内核 5.4.210 不在支持 KMI 内 → 安装器报「未匹配内核」并写 `install_kmi.txt`，
  未强装 LKM；同步后 `.cache.files` 57/57、`integrity=ok`；`root_manager=APatch`、`apatch_userland=1`、
  `allow_lkm=0`、`coexist_mode=none`；无 SUSFS 后端时 `apply` 返回非零并记 `apply_result=skipped`、`rules=0`。
  另在真机 mksh 上复核信号清理、锁 TTL 回收策略、`cfg_get`/`conf_get` 解析差异。
  **未验证**：有 SUSFS 后端时的规则下发（该机需启用 `susfs_lkm_54` 才有 `/proc/susfs_*`）、开机阶段全链路。
- 版本说明：1.3.4-dev 仅为开发线，从未发布；1.3.3 是 fork LKM 的首个发布版。

## 1.3.0（已发布 · 2026-11-22）

构建：13,208,268 B，sha256 `b4777ac9856560a2336227f58b162d35465a01049a9a73a769ee0a8829424552`，manifest `417d27de…`。
离线 **55/55**、Vitest **56/56**、门禁 **6/6**、`I18N_OK keys=197`；两次构建字节一致。

- 首次配置向导（五步）；`wizard.ts` 的 `buildWizardBundle()` 在规则未加载时抛错（audit B1）
- `state/.lock.mutex` 按 mtime/pid 回收（audit B2）；AVC 开启时记录原值、关闭仅在"当前确为伪装值"时还原（audit M1/R2-1）
- pstore 崩溃归属单次分类 + 递增窗口（512 KB → 4 MB → 全文件），解析不出触发行时标 `crash_evidence=unknown`（audit R2-2）
- `withBusy` 改用任务计数，并发时 busy 不提前复位（audit R2-3）
- 真机：`integrity=ok`、`rules=11`、AVC 参数按配置设置与还原、残留 mutex 自动回收

## 1.2.9（已发布 · 2026-11-20）

构建（= 发布资产，下载回验一致）：13,192,648 B，sha256 `b1a3fd4f60ffe934c23e6cb36151538f45c43a3a3197943157e5b3eda0faf618`，
manifest `0700c256…`；tag `v1.2.9`。
离线 **40/40**（tag 内脚本数）、门禁 **5/5**。

- `status`：同一 boot 内探测结果缓存（`state/.probe_cache`），7 个 pid_guard 字段与规则数统计改内建读取；
  设备交错 A/B 中位数 2.29 s → 1.29 s（最好 0.90 s），未达 0.5 s 目标，剩余为解释开销
- `set_bundle`：段格式 `<字节数>:<base64>`，截断 payload 实测被拒（`长度不符：期望 18，实际 6`），v1 仍兼容
- 缓存击穿：`index.html` 里的 `app.js?v=<内容 sha256 前 8 位>` / `app.css?v=…` 由 `vite.config.ts` 在构建时写入，
  内容不变则 URL 不变（构建仍可复现），内容一变 URL 必变 —— 避免 WebView 继续用旧 bundle
- 日志去重：设备实测一次 pid_guard 真实加载写入 `Loaded kernel module` **1 条**（来自 `ksud insmod`）+ `[i] pid_guard 已加载（KMI 6.6，参数已生效）` **1 条**，此前是同一句重复两次
- 时间戳：`now_stamp()` 在年份不可信时输出 `开机+Ns（RTC 未同步）`；`load.sh`/`apply.sh` 块头与 `pid_guard.status` 的 `ts=` 均已切换；`apply.log`/`load.log` 中不再新增 `1970-` 记录
- 卸载无操作不再写日志（`pid_guard 未加载，无需卸载` 只在实际卸载时才由 `[-]` 行体现），状态仍记 `skipped`
- 设备（Android 16 / 6.6.77 / SukiSU）：`module_version=1.2.9`、`integrity=ok`
- 其余与 1.2.8 相同（WebUI、主题、接口、PID Guard 默认关闭）

## 1.2.8（已发布 · 2026-11-19）

构建（= 发布资产，下载回验一致）：13,186,088 B，sha256 `0a7557cb85de3a4cb861df5197ceb43d14332bd40de6a714ad4a8b6136475258`，
manifest `97b570cd…`；tag `v1.2.8`。
离线 **37/37**（tag 内脚本数）、门禁 **5/5**。

**前端（Vite + Vue 3 + TS 重写）**

- 产物：`webroot/` 合计 175,650 B（`assets/app.js` 109,085 B、`assets/app.css` 11,714 B、`contributor.jpg` 54,062 B、
  `index.html`、`.build.json`）；打成 IIFE 经典脚本，产物内无 `type="module"` / `import` / `import.meta`
- 主题：`data-theme="cool|warm"` + CSS 变量两套；数值取自社区原版（cool 22/14、warm 18/10，按钮 999/11，开关 48×26 / 44×26）
- 布局：固定高度 + 内容区内部滚动，页签静态定位（无 `position: fixed` / `sticky` / `backdrop-filter`）
- 设置持久化：`localStorage` 存主题与语言；`?theme=cool|warm` 可临时预览且不落盘
- 设置保存：双层 base64 线格式（每段 b64 → `|` 连接 → 整体 b64），与 `ctl.sh set_bundle` 严格对应；
  三道防线（段数=8 / 非空段解出 0 字节 / 重编码一致）拦非法与半截编码；4 字节边界截断检测不到（见 BACKLOG ISS-008）；
  单层编码会被拒绝（`rejected: decode config.ini (空输出)`），不再出现 1.2.8 早期的「保存即清空配置」回归
- 无 `eval` / `new Function`；`v-html` 只绑定硬编码 SVG 图标；外链仅头像（失败回退首字母）与公告 JSON（6 s 超时、静默失败）

**PID 隐藏页与默认值**

- 出厂 `enabled=0`；`customize.sh` 仅在「旧配置与 1.2.7 出厂原样逐字节相同」时迁移，用户改过的不动
- 安装期临时文件（`.pid_guard.conf.new`、1.2.7 遗留 `pid_guard.conf.tmp.*`）在 `customize.sh` 末尾统一清理

**接口性能（设备实测，`time` 内建）**

| 命令 | 之前 | 现在 |
|---|---|---|
| 配置页数据 `get_bundle` | 8 次往返 | **0.18–0.29 s**（1 次） |
| PID 页数据 `pid_guard_bundle` | ~2.3 s（含完整 status） | **0.12–0.19 s**（1 次） |
| `ctl.sh status` | 2.06 s | 1.64–1.77 s（仍偏慢，见 `docs/BACKLOG.md` ISS-001） |

**未验证**

- 其余 5 套 KMI；冷启动首次装载（临时 root 重启即失效）
- 真机 WebView 内的极端窄屏（&lt;360px）与深色模式组合

## 1.2.7（已发布，2026-11-18）

构建：13,183,411 B，sha256 `574a466357ff698d2cbee635fa3ffa08330b12837dadc0d6cd949cd24099dd5e`，
manifest `8d93ac3c…`；同源码重建字节一致。离线 35/35、门禁 5/5、`I18N_OK`。

**Probe PID Guard（自研内核模块，Beta）**

- 装载：`ctl.sh pid_guard_reload` → `loaded=1`、`visible=0`、`hidden=1`、`result=ok`、`kmi=android15-6.6`
- 隐藏：`/proc/modules` 命中 0；`/proc/susfs_hide_modules` 名字含 `generic_pid_guard`
- sysfs：`parameters/` 三个文件 `-r--r-----`（0440）；`su 2000` 读 0400 对照文件为 Permission denied，参数文件对该 uid 不可见
- 参数即时生效：改 `target_uids` 后 `/sys/module/generic_pid_guard/parameters/target_uids` 立即变化
- 关闭：`enabled=0` → `result=unloaded`、`/sys/module` 消失、隐藏名单回到 `susfs_guard_lkm kernelsu`；改回 → 恢复
- 配置校验：`target_comms=*` / `target_comms=$(reboot)` / `target_uids=abc` / 两侧全空 → 全部 `rejected`，旧配置哈希不变
- 未验证：其余 5 套 KMI（只编译）；冷启动首次装载（临时 root 重启即失效）

**sus_path 目录重建**

- 首次 apply → 规则带真实 inode；不改动再 apply → `[=] 已存在`（无 churn）；
  删除重建后再 apply → `[i] inode 已变，撤销旧规则后重加` + 新 inode 落表
- 前提：`replace_rules=0` 才会走到该分支；`=1` 时每次全量重建，同样能恢复

**匿名统计**

- 开关在「关于」页，切换即写 `config.ini` 并生效；关闭立即删除 `state/server_token`
- 设备实测：`set_stats 0` → 值 0 且 token 删除；`set_stats 1` → 值 1、token 重签、`stats.log` 记 `reported version_code=19`
- 失败上报：`state/failures` 落盘（700/600），`/sdcard/Download` 不新增；`{"ok":true}` 返回正常
- 服务端只接受 1.2.7 / 19；1.2.6 请求返回 400

## 1.2.6 候选（手动验证）

- 设备：Xiaomi 15 Ultra（8e483448），SukiSU，LKM r18.9，android15-6.6。
- 安装 1.2.6 后 `version=1.2.6` / `versionCode=18`，`lkm_present=1`、`rules=13`、`apply_result=success`、`integrity=ok`、`autoload=ok`。
- `sus_path_loop`：测试路径 apply 后在 `/proc/susfs_path` 出现；清空/恢复配置后测试规则消失；`export_log` 生成 `/sdcard/Download/susfs_allinone-log-*.txt` 且含 status/load/apply。
- `install_key`：`state/install_key` 65 B、`-rw-------`，`install_id` 为 16 位 hash；重复调用不重签。
- 未验证：真实 WebView 公告 fetch/CORS、Magisk/APatch 上的 set_perm 与 updateJson UI、所有 KMI 冷启动。

## 未验证

- 其余 7 个 KMI（只有上游 `.ko`）；
- Magisk 真机冷启动；
- APatch 真机全链路；
- 官方 KernelSU / ReSukiSU / BakaSU / KernelSU Next 实机；
- 长期稳定性、卸载/重载、升级路径。

## 已知限制

- **sus_path 持续隐藏缺口**：目标目录被删除重建后，旧 inode 规则失效；重新挂接原型（≤2s 窗口）未合并。
- **APatch 实验性**：真机未验收；APatch Manager 安装、真实 ABI/符号、WebUI 卡片交互未验证。
- **Magisk**：代码适配，未做真机冷启动验证。
- **dmesg 受限设备**：KernelPatch 探测可能显示 `unknown`，不影响加载策略。
- **默认隐藏 /data/adb**：`config/sus_path.txt` 默认包含 `/data/adb`；NeoZygisk v2.4 + r18.8 有外部反馈的 zygote 循环重启风险，使用 NeoZygisk 时必须删除该行；模块/SUSFS 不支持从已隐藏父目录排除子目录（本环境未复现）。
- **用户态取 LKM 状态**依赖管理器 `ksu_susfs` 或模块回退二进制；都不可用时只能看日志。
- 临时 root 每次重启都要重新注入，不是模块能修复的。
| 1.3.2 换上游 ver2.3.0 的 .ko | android15-6.6 加载 4,533,936 B / 124 symbols；rules=16、integrity=ok（真机） |
