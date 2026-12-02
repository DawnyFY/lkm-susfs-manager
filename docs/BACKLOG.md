# 待办与已知问题

记录**已知但不在本次版本修**的问题、修法与验收标准，避免口头承诺丢失。
每条包含：现象 / 证据 / 根因 / 修法 / 验收 / 影响面。

---

## ISS-001 · `ctl.sh status` 耗时 2 秒（下一次更新修）

> Issue: [#9](https://github.com/DawnyFY/lkm-susfs-manager/issues/9)

**状态**：已定位，未修（1.2.8 不含）
**影响**：状态页首屏、`status` 相关的所有脚本调用
**优先级**：中（用户可感知，但不影响正确性）

### 现象

状态页从打开到出数据约 2 秒，「检测中」停留明显。

### 证据（设备实测，`time` 内建）

| 命令 | 实测 |
|---|---|
| `sh ctl.sh status` | **2.06 s**（real）/ 0.73 s user / **1.60 s sys** |
| `sh ctl.sh pid_guard_bundle` | 0.12 s |
| `sh ctl.sh get_bundle` | 0.18 s |
| `sh -c true`（基线） | 0.01 s |

逐项测量 `status` 内部每个 helper：`real_kernel_release` 0.02s、`_susfs_detect` 0.00s、`select_susfs_bin_fast` 0.00s、`show version` 0.01s、`show variant` 0.00s、`kernel_config_get` 0.07/0.05s、`cfg_load` 0.01s、`ksu_branch` 0.08s、`kernelpatch_*` 0.03–0.06s、`_cf_state` 0.03s、`bootloader_state` 0.02s、`install_id` 0.09s —— **合计约 0.5 s**。

### 根因

**不是某条命令慢，而是进程创建次数**：`status()` 里有 **47 处 `printf`** 输出字段，其中约 30 个字段用 `$(...)` 取子 shell（`grep`/`cut`/`stat`/`getprop`/`dumpsys` 之类），每次 fork+exec 约 30–50 ms，累计 1.2–1.5 s —— 与 `sys` 时间 1.60 s 吻合。

### 修法（方案 3：减少 fork，一次装载）

目标：**`status` 从 2 s 降到 0.5 s 以内**，输出字段与顺序保持不变。

1. **配置与模块信息一次装载，不 fork**
   - `config.ini`：用 `while IFS='=' read -r k v` 一次读入，`case "$k"` 赋给变量（替代每字段 `grep | cut`）
   - `module.prop`：同样一次读入 `version` / `description` / `versionCode`
   - `state/` 下的若干小文件（`apply_result`、`apply_fails`、`fail_count`、`boot_stage_completed`）用 shell 内建读取（`read` 或 `while read`），不再各起一个 `cat`
2. **`/proc` 类读取合并**
   - `/proc/susfs_path` 只读一次，规则数用一次 `while read` 计数（替代 `grep | grep -v | sed | awk | sort -u | wc -l` 六段管线）
   - `/proc/susfs_hide_modules` 只在需要时读一次并复用（`hide_kernelsu` 与 PID Guard 的 `hidden` 共用）
   - `/proc/modules` 读一次，`generic_pid_guard` 的 `visible` 与 `ksu` 相关判断共用
3. **按启动缓存无法变的值**
   - `ksu_branch`（0.08s）、`bootloader_state`（0.02s）、`kernelpatch_*`（0.03–0.06s）结果写 `state/.probe_cache`，键为 `/proc/sys/kernel/random/boot_id`；换启动即失效
   - 若有 `ksu_susfs` 版本缓存，键为二进制的 `size+mtime`（升级二进制自动失效）
4. **可选：合并多次 `stat`**
   - `stat -c %Y` / `stat -c %s` 两处改为一次 `stat -c '%Y %s'` 再拆分

### 现成的护栏（已落地）

- `tools/fixtures/status.baseline`：1.2.8 设备上抓取的 **49 个字段名与顺序** + volatile 列表
- `tools/test_status_keys.sh`：断言 `ctl.sh` 仍然输出基线里的每个键（离线可跑，已并入 37 个测试）
- 重构后建议：抓一份新的 `ctl.sh status` 输出，与真实运行时输出逐字段 `diff`（除 volatile）

### 验收标准

- [ ] `time sh ctl.sh status` **< 0.5 s**（设备实测，连续 3 次）
- [ ] 输出**键集合与顺序**与当前完全一致（见下方契约），逐字段与旧版比对无差异
- [ ] 现有离线套件 36+ 全绿；`webui` 的 Vitest 39+ 全绿
- [ ] 缓存失效正确：换 `boot_id` 后 `ksu_branch` / `kernelpatch_*` 重新探测（人为改 boot_id 文件验证）
- [ ] 二进制替换后版本缓存失效（改 mtime 验证）

### 输出契约（重构后必须一字不差）

```
module_version install_id description kernel kmi lkm_present susfs_kernel lkm_variant
lkm_version rules hide_kernelsu marker auto_load root_manager ksu_bin ksu_bin_path
selinux fail_count apply_fails pid_guard_enabled pid_guard_loaded pid_guard_visible
pid_guard_hidden pid_guard_result pid_guard_uids pid_guard_comms kernelpatch
apatch_userland kernelpatch_kernel kernelpatch_version coexist_mode allow_lkm
config_ksu config_ksu_susfs apply_result boot_stage_completed backend_kind
backend_interface_detected abi_match integrity lkm_size sus_mount try_umount
autoload bootloader crash_evidence effect_verified force_bl_unlocked
tool_query
```

> 注：上表是去重后的键名；**实际顺序以 `tools/fixtures/status.baseline` 为准**（已在设备抓取）。
> 重构时把新输出与该基线逐字段比对，除 `[volatile]` 段列出的字段外必须完全一致。

### 影响文件

- `module/ctl.sh`（`status()` 与 `pg_status_fields()`）
- 可能新增 `module/status_collect.sh`（把采集逻辑单独成文件，便于单测）
- `tools/test_status_keys.sh`（新增：断言键集合，防重构漏字段）

---

## ISS-008 · `set_bundle` 无法检测「4 字节边界截断」

> Issue: [#10](https://github.com/DawnyFY/lkm-susfs-manager/issues/10)

**状态**：已知未修（1.2.8 不含），定级 minor
**影响**：仅当调用方把 payload 截在 base64 的 4 字符边界上时

WebUI 保存走双层 base64：每段 `b64(内容)` → `|` 连接 → 整体 `b64`。
`ctl.sh` 已有三道防线：段数必须为 8、非空段解出 0 字节即拒绝、解出内容重编码必须与原始段一致。

但**重编码比对抓不到「合法的截断」**：把某段 base64 从尾部截到 4 的倍数长度，它仍是合法 base64，
解码得到的是内容前缀，重编码也一致 —— 实测（toybox）返回 `saved` 并写入截断内容。

为什么不在 1.2.8 修：真实链路里的超长是 `ARG_MAX` 硬失败（`Argument list too long`，exec 直接失败、
不写文件），不会截断；要彻底覆盖需要在线上格式里带长度或校验和（第 9 段或 `len:b64`），
属于改协议 + 改前端 + 改测试 + 真机复验，风险大于收益。

**下一步方案**：把线格式升级为 `len1:b64_1|len2:b64_2|…`（`len` 为解码后字节数），
`ctl.sh` 校验 `解码长度 == len`，前端 `buildBundlePayload` 同步；`tests/bundle-wire.spec.ts`
与 `tools/test_bundle.sh` 增加截断用例（toybox 与 GNU 都要跑）。

## 其它已知但未修项（沿用既有结论）

| 编号 | 问题 | 结论 |
|---|---|---|
| ISS-002 | `updateJson` 指向 `raw.githubusercontent.com`，本机两次直连超时 | 建议改成 `https://susfs.stdawns.top/update.json`（站点已在跑），需同时改 `module.prop` 并重建 |
| ISS-003 | 符号兼容闸门（`susfs-guard` 的做法） | 不照搬：零地址内核上用户态拿不到符号表；改为失败归因（见 `docs/28-gap-vs-susfs-guard.md`） |
| ISS-004 | `doctor.sh` 体检脚本 | 值得做（对报障最有用），约半天 |
| ISS-005 | 防变砖三段式（暂停 → 计数 → 自动禁用） | 值得做，需真机重启序列验证 |
| ISS-006 | 站点 `public/SHA256SUMS` 与公告的版本口径 | 必须与 GitHub Release 同批更新 |
| ISS-007 | 冷启动首次装载 | 未验证（临时 root 重启即失效，需用户配合重新注入） |

| ISS-009 | `set_bundle` 单次约 70 KB 原始内容上限（`ARG_MAX`） | 已在 `docs/CONFIG.md` 说明；超限为硬失败、不写半截文件，暂不改分段提交 |

## ISS-00x · 源码快照丢失软链接导致 6.12/6.18 无法构建（已解决）

**状态**：已解决（2026-12-01）。8 个 KMI 全部出新产物。

**现象**：`make gki_defconfig && make prepare` 在 vdso 阶段失败：

```
arch/arm64/include/asm/vdso/gettimeofday.h:27:31: error: use of undeclared identifier '__NR_gettimeofday'
```

`make archprepare` 确实执行了 `SYSHDR`，但 `arch/arm64/include/generated/uapi/asm/unistd_64.h`
只有 147 字节 / 1 条 syscall。

**根因**：`D:\kernel-src\android1{6-6.12,7-6.18}-src` 是从仓库导出的快照，**git 里的软链接被展开成了
普通文本文件**——`arch/arm64/tools/syscall_64.tbl` 的内容就是一行
`../../../scripts/syscall.tbl`。`scripts/syscalltbl.sh` 把这一行当成表读，自然产出空表，
vdso 就拿不到 `__NR_gettimeofday`。整个快照里共有 41 个这样的伪文件（其余多在 selftests 下，
不影响构建）。

**修法**：`tools/qemu/fix_symlinks.sh <tree>` —— 扫描「小于 200 字节、内容是相对路径、目标存在」的
普通文件并恢复成软链接。修复后 `unistd_64.h` 变成 8763 字节 / 319 条 syscall，
`prepare` 与 `modules_prepare` 全过，LKM 正常构建。

**复现命令**：

```sh
bash tools/qemu/fix_symlinks.sh /mnt/d/kernel-src/android16-6.12-src   # 9p 上会慢，可只修 arch/arm64/tools
make -C <tree> O=<out> ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- archprepare prepare modules_prepare
TOOLCHAIN=clang bash tools/qemu/build_fork.sh android16-6.12 <out> /tmp/fork-133-build
```

**验收**：8 份产物 `readelf -sW | grep -cE 'spoof_prop|prop_spoof|bl_mrb'` 分别为
18/18/18/18/18/18/27/23；`build_module_zip.py` + `check_zip.py` 通过。

> 注意：从压缩包/导出快照构建内核源码前，先确认软链接没有退化成文本文件，否则会得到空表、
> 空头文件这类很难定位的失败。

## ISS-00y · 通用 KO 不能引入 GKI 拿不到的符号（已定案，实现已改）

**现象**：新版本 KO 在小米 15 Ultra（6.6.77 GKI android15）上 insmod 直接重启/失败。

**证据**（内核日志，plain insmod 时由内核打印）：

```
susfs_guard_lkm: Unknown symbol filp_open (err -2)
susfs_guard_lkm: Protected symbol: kernel_read (err -13)
```

**根因**：属性区重写层直接调用了 `filp_open` / `kernel_read` / `pagecache_get_page` /
`put_page`，其中前两个在该内核的模块可解析符号表里不存在。与"能加载的旧 KO"做未定义符号对比，
新增了 8 个依赖：

```
filp_open filp_close kernel_read pagecache_get_page
__folio_put __page_pinner_put_page page_pinner_inited kasan_flag_enabled
```

**修法（两层）**：

1. **运行时解析 + 缺符号自我禁用**（按用户设计）：`spoof_prop.c` 改为通过
   `ksu_kallsyms_lookup_name()` 解析上述函数指针；任何一个解析不到就让该层 `init` 返回
   `-EOPNOTSUPP`，主模块照常加载、其它层不受影响。这样一份通用 `.ko` 在 5.10~6.18 任意内核都能加载。
2. **构建树必须关 KASAN**：测试树的 `CONFIG_KASAN=y` 会让变长 `memcpy/memset` 拉进
   KASAN 拦截器，产生 `kasan_flag_enabled` 这个 production 内核没有的符号。改成
   `scripts/config -d KASAN ...` 并 **重新 `make prepare`（刷新 autoconf.h）** 后重建，
   未定义符号与旧 KO **完全一致（126 个，零差异）**。
   > 注意：只改 `.config` 不重新 prepare，模块仍按旧 autoconf 编译，改了等于没改。

**验收**：`readelf -sW <ko> | awk '$7=="UND"{print $8}' | sort -u` 与已知可加载版本逐行一致；
真机单次 insmod 成功（待设备接回后确认）。

## ISS-00z · 6.x 真机加载与属性层崩溃（已定位：kCFI 原型不匹配）

**背景**：fork LKM 在小米 15 Ultra（6.6.77 GKI android15）上一加载就硬复位；设备配置构建可加载后，
启用 `prop_spoof` 又立刻复位。

**最终根因（QEMU 复现 + 真机验证）**：运行时按 kallsyms 解析的函数被**手写原型**调用，
与内核真实原型类型不一致，kCFI 在间接调用处直接 trap：

```
Internal error: Oops - CFI
CFI failure at spoof_prop_param_set+0x86c
  (target: pagecache_get_page+0x0/0x5c; expected type: 0x465b0ea5)
```

`pagecache_get_page` 的第 3 个参数在 6.5+ 是 `fgf_t`（`unsigned int`），我们写成了 `int`。
kCFI 按原型算哈希，`int` ≠ `unsigned int`，于是每次调用都跳 `brk`。5.4 上确实是 `int`，
所以 Mi 11 Ultra 一直正常。

**修复**：函数指针类型改为从内核声明推导，编译期自动跟随版本：

```c
static typeof(pagecache_get_page) *fn_pagecache_get_page;
static typeof(filp_open) *fn_filp_open;
static typeof(kernel_read) *fn_kernel_read;
static typeof(filp_close) *fn_filp_close;
```

`typeof()` 不产生符号引用，仍只靠 kallsyms 取地址，不会重新引入"未导出符号导致加载失败"。

**验证证据**：

| 环境 | 结果 |
|---|---|
| QEMU 6.6.77（修复前） | 复现 `Oops - CFI`，同一函数 |
| QEMU（修复后） | `applied, 2 record(s)`，无 CFI 失败 |
| 15U 真机（修复后） | `load_rc=0`；`partition.system.verified` **2 → 1**；`records=9`；uptime 连续未复位 |

**同批修复的第二个真实缺陷**：`drop_page()` 直接调用 `__folio_put`/`__put_page`，
跳过了引用计数递减；属性页同时被页缓存和 `pagecache_get_page` 持有引用，
无条件最终释放会释放仍有引用的页。已改为先 `folio_ref_sub_and_test`/`page_ref_dec_and_test`。
另外 6.6 根本没有 `__put_page`（`mm/swap.c` 只有 `EXPORT_SYMBOL(__folio_put)`），已按版本分支处理。

**构建脚本缺陷**：原顺序是先把 KO 复制到 `$OUT` 再校验输入哈希，校验失败仍留下一个"看起来可发布"的产物，
批量脚本又以文件存在判定成功。已改为先校验后发布，缺失的 `Image`/`vmlinux`/`Module.symvers`
在 `inputs.sha256` 里显式记 `ABSENT`。

**已撤回的两条错误结论**（曾写进本文件，现明确删除）：

| 撤回的结论 | 为什么不成立 |
|---|---|
| "构建树必须是目标设备自身的 `/proc/config.gz`" | 只在单台设备上观察到一次；QEMU 中把"按设备配置编的模块"加载进另一份配置的内核，`load_rc=0`。真正的崩溃原因是上面的 CFI |
| "6.1 起 folio 组织导致属性层不兼容" | 误判，遮蔽了引用计数缺陷。版本护栏已删除，属性层在 6.6 上实测可用 |

**发布口径（已更新）**：主线按**官方 GKI 基线**（对应 KMI 的官方源码 + `gki_defconfig` + 独立干净输出目录）
构建，设备配置构建只作为排障对照，不冒充通用版本。每个 KMI 一份产物，
"可发布"的判据是三件套齐全（`Image`/`vmlinux`/`Module.symvers`）+ QEMU 矩阵通过 + 至少一台真机验收。

## ISS-010 · 运行时符号解析的 CFI/ABI 审计

CFI 只在**被校验的间接调用点**才会 trap。逐点核对全部解析点：

| 位置 | 用法 | 结论 |
|---|---|---|
| `spoof_prop.c` | CFI 校验下的间接调用 | **唯一真实风险点**，已用 `typeof()` 对齐内核原型 |
| `ksu_allow_gate.c` | `(bool (*)(uid_t))` 强转，包在 `__nocfi noinline` 里 | 该调用点不做 CFI 校验，不会 trap；剩余风险是原型语义 |
| `ksu_umount_gate.c` | 同上 | 同上 |
| `susfs_fp_hook.c` | ftrace/kprobe 注册 | 风险属结构体布局（ABI），不是 CFI |

**口径**：`typeof()` 保证的是"与**构建时**头文件一致"，不保证与**运行内核**的内部接口一致。
`__nocfi` 只是让校验不触发，不等于原型正确。所以：

- 解析成功 ≠ 接口可用；
- 加载成功 ≠ 功能可用；
- 内部接口功能必须在真机上逐项验收，不能由符号解析推断。

---

## ISS-013 · 6.6 发布包在 15U 上加载即重启（已修，1.3.4-dev）

**现象**：小米 15 Ultra（`6.6.77-android15-8-…-4k`，KSU）开机或手动加载
`lib/fork/susfs_guard_lkm-android15-6.6.ko`（761576 B）时设备硬复位，无 panic、
无 CFI 打印、pstore 为空；两次后 `boot_guard` 暂停自动加载。

**证据**：
- `load.log` 两个时间点：official（4533936 B）加载成功；fork（761576 B）在打印
  `init_module(..., expose_proc=1)` 后日志中断。
- 同一设备、同一加载器、同一内核：`devfix66.ko`（763040 B）加载成功并可工作；
  重建产物（815056 B）同样成功，`/sys/module/susfs_guard_lkm` 出现、36 个参数、
  inline hook 与 sus_path 全部 armed，uptime 无跳变。
- 符号表对比：两者函数集合完全一致（各 624 个），差异只有
  `kasan_flag_enabled`（devfix/重建有，761576 无）。
- 构建树对比：`dev77` 为 `CONFIG_KASAN=y` + `KASAN_HW_TAGS=y`（与真机
  `kasan.stacktrace=off` 一致）；`/root/kb/6.6` **无任何 KASAN 配置**，且该树
  曾被 `-d DEBUG_INFO_BTF` + `olddefconfig` 改过，generated 头与
  11-28 的 `vmlinux`/`Module.symvers` 不自洽。

**根因**：761576 那份是拿**与真机配置不符且被改过**的 `/root/kb/6.6` 编出来的，
在 `init_module` 早期即崩；不是 ABI/CFI/sus_path 逻辑缺陷，也不是时机问题。

**修法**：用与真机一致的 `/root/kb/dev77` 重编 →
`815056 B, sha256 81ce0af5…`，已替换 `module/lib/fork/…android15-6.6.ko`，
`lib/symbols/android15-6.6.symbols` 同步为 126 条（零漂移）。

**验收**：真机 `susfs_insmod` 返回 `loaded (vermagic fixup not needed)`、
`/sys/module/susfs_guard_lkm` 存在、dmesg 有 `loaded.` 收尾、无重启。

**影响面**：发布流程纪律——**不得**用被改过配置的树编发布产物；
QEMU 全绿不能替代真机加载验证。其余 7 个 KMI 仍只有 QEMU 证据。

### ISS-013 补充：其余 KMI 的构建树核查（同日）

用 `scripts/extract-ikconfig vmlinux` 反查「内核实际编译时的配置」，与树里当前 `.config` 比对：

| KMI | 树 | 差异 | 处置 |
|---|---|---|---|
| android14-6.1 | `f-android14-6.1` | 11 行，仅 KASAN 相关 | 恢复原配置后重编（`851920`，`10456b97…`） |
| android16-6.12 | `x-android16-6.12` | 11 行，仅 KASAN 相关 | 同上（`822992`，`21dbcf81…`） |
| android17-6.18 | `x-android17-6.18` | 11 行，仅 KASAN 相关 | 同上（`843384`，`d7c424e4…`） |
| android13-5.15 | 来源不明（`build.env` 被覆盖） | — | 改用干净的 `f-android13-5.15` 重编（`679544`，`414887492…`） |
| android12-5.10 / android13-5.10 / android14-5.15 | `f-*` | 0 | 未动 |

补充事实：这三棵树的配置差异**只涉及 KASAN**，不含改变结构布局的选项，重编产物尺寸与原产物完全相同——所以它们不属于 6.6 那种错配。6.6 崩溃的真实机制在该树与 `dev77` 相差 **73 行**配置，含
`CONFIG_SECURITY_SAFESETID`、`CONFIG_SECURITY_SELINUX_AVC_HASH_BITS` 等改变 LSM 挂载点/布局的项；
模块按头文件偏移往 LSM 链表插入 hook，偏移不符即等于向内核写错地址。

新增门禁 `tools/check_build_tree.sh`：出包前用 `extract-ikconfig` 证明「树 config == 内核 config」，
不一致直接拒绝；`.config` 晚于 `Module.symvers` 时给 WARN 要求人工确认。
### ISS-014 · 前后端检修（本轮，未发布）

前端：
- `LogTab` 清理日志后卡死：`withBusy` 内又 `await load()` → `runSerial` 自锁，busy 永不释放。拆出非排队 `readLogs()`，错误态保留刷新入口，卸载清理确认计时器。
- `api.parseBundle` 把损坏响应吞成空配置：改为拒绝缺段/重复已知段/损坏 base64 与 UTF-8，合法空段（含 config 空）照常接受。
- `Wizard` 保存按钮只依赖局部 busy → 连击重复提交；改为提交入口同步置 busy。
- `PidTab` 不检查 `pgReload` 的返回码 → 非零仍提示成功。
- `store.withBusy` 用 `taskDepth>0` 判嵌套，把**独立并发**调用当嵌套直接执行，串行队列失效（实测 B 整段跑在 A 之前）。改为真正串行，并写明「任务体不得再调 withBusy」的契约。

后端：
- `ctl.sh get_bundle` 管道吞错：`base64|tr` 失败仍 rc=0 且输出污染响应。改为分段检查、暂存后一次性输出，失败非零。
- `set_config` 忽略 `mv` 与 `disable_autoload` 标记同步失败仍回 `saved`；`set_file` 不检查 `mv`。均改为失败非零且不报 saved。
- `validate_config_file` 未校验已知布尔键值域（`auto_load=garbage` 可保存成功）；现只对已知布尔键要求 0/1，未知键仍放行。
- `cfg_get` 只剥「空格 + #」，`cfg_load` 剥「任意空白 + #」→ 同一行两个读者结果不同。已统一。
- `status`：`fail_count` 非数字时原样输出，现规范为数字；`lkm_size` 固定统计官方包，现跟随 `lkm_pick_ko` 选择的候选。

验证：webui `vitest` 15 文件 /154 项、`vue-tsc` 通过；`tools/test_save_guard.sh` 新增 17 项；后端脚本套件 70 通过，5 个**既有**源码文本守卫（`test_legacy_fixes` / `test_lock_wait` / `test_gate_release_notes` / `test_config_audit_133` / `test_fork_guard`）因早前改动而与源码字面量不符，属守卫过期，非本轮行为回归——待单独更新，注意它们会掩盖真实回归。

未做：`module/webroot` 产物未重建（需 `npm run build` 后重装模块），本轮未装设备、未重载内核。
