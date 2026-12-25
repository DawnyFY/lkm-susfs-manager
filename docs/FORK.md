# FORK：上游 LKM 的 fork 计划（1.3.3 起）

> 状态：已基于上游 `v2.4.0-r9` 源码 + 本项目 4 个补丁重编 8 个 KMI 的 fork KO；
> 源码、补丁与基线校验见 `source/upstream-lkm/VENDORED.md`。

## 为什么 fork

三件事逼出来的：

1. **上游不导出符号**：`v2.4.0-r9` 的 `__ksymtab` 为空，别的模块无法复用它的 loop / uname / try_umount 实现
2. **管理器自带 `ksu_susfs` ABI 不符时能力腰斩**：这三条命令只有 supercall 通道
3. **`avc_spoof` 改 scontext 会被检测器判「审计被改写」** —— 只有改内核侧「不产生记录」才能根治

## 许可与合规

- 上游 GPL-2.0，fork 仍是 GPL-2.0；`source/upstream-lkm/LICENSE` 原样保留
- 发布二进制时源码在仓库同版本可查；`provenance.json` 需记录「fork 自 v2.4.0-r9 + 补丁列表」
- 补丁文件本身也随仓库分发，便于他人复现构建

## 补丁规划（每条一个 commit，便于 rebase）

| # | 补丁 | 目的 | 触及文件 |
|---|---|---|---|
| P1 | 增加 `/dev/susfs_guard`（misc device，写文本命令） | 让 shell 不依赖 `ksu_susfs` 也能下发 loop / uname / try_umount | 新增 `kernel/susfs_guard_ctl.c` + `Makefile` 一行 |
| P2 | `avc_audit` 路径改为「按域丢弃」而非「改 scontext」 | 消除检测器的「审计上下文被改写」判定 | `kernel/susfs_avc_spoof.c` |
| P3 | 默认关闭 `pr_info` 噪声（编译期开关） | 新 .ko 一次加载近千行日志，本身是检测面 | `kernel/*.c` 的日志宏 |

### P1 的接口设计（不用 ioctl）

内核模块里 ioctl 需要用户态配合编译，而我们希望 **shell 直接能写**，所以用 misc device + 文本协议：

```
/dev/susfs_guard   (0600 root)
  写入一行，内核解析后执行：
    loop_add <path>            → 对应 sus_path 的 loop 规则（路径稍后出现时自动隐藏）
    loop_del <path>
    set_uname <release> <version>
    try_umount <path>
  读取：返回上一行命令的结果（0 / -errno）
```

内部入口已经确认存在（同模块内直接调用，不需要导出）：

| 命令 | 上游内部函数 |
|---|---|
| path / loop | `kernel/sus_path.c:3110  void sus_path_supercall(unsigned int cmd, void __user **arg)` |
| uname | `kernel/susfs_uname.c:74  void susfs_uname_supercall(void __user **arg)` |
| try_umount | 需在 `kernel/ksu_umount_gate.c` / `sus_mount*.c` 里定位（Phase 1 第一步） |

⚠️ 这些函数吃的是 **user 指针**（内部 `copy_from_user`）。P1 的写法是：
在 `write()` 里把文本解析成 `struct st_susfs_*`，在栈上构造一个用户可寻址的临时缓冲区，
再把指针传进去；或者把 supercall 里 `copy_from_user` 之后的核心逻辑抽成 `_locked` 版本。
**这一点要在 Phase 1 先读透 `sus_path.c:3110` 再定**，不能想当然。


### 实施结论（2026-11-28，读透源码后修正方案）

原计划「新增 `/dev/susfs_guard` 字符设备」被源码调研推翻：

- 上游**已经有**可写的 proc 节点：`proc_create("susfs_path", 0777, ...)` + `sus_path_proc_write()`
  → `sus_path_command()`，原生支持 `add` / `del` / `clear`
- loop 的 pending 机制（`sus_path_pending_arm()` / `sus_path_resolve_pending()` / 延迟重试）**已经存在**，
  只是只有 supercall 的 `CMD_SUSFS_ADD_SUS_PATH_LOOP` 能触发
- `try_umount` 已在上游标为 deprecated（`CMD_SUSFS_ADD_TRY_UMOUNT /* deprecated */`），全仓无实现
  —— 设备 dmesg 里「本内核未实现 try_umount」是准确的

所以 P1 改成两步小改：

1. 把 supercall 里「允许 pending 的建条目逻辑」抽成 `sus_path_add_entry(pathname, allow_pending, self_protect)`
2. `sus_path_command()` 增加 `add_loop <path>` 分支，调用该函数（`allow_pending=true`）

`sus_path_command_check()` 同步接受 `add_loop`，否则参数路径（`hide_list=`）会判非法。

编译验证：WSL 6.6 树，`make ... KBUILD_MODPOST_WARN=1 modules` rc=0，产物 4,518,976 B
（未打补丁 4,517,480 B），`strings` 命中 `add_loop`。
## 构建

上游自带 `.github/workflows/build-ddk.yml`（Android DDK）。fork 后照抄同一套：

```
矩阵     5.10 / 5.15 / 6.1 / 6.6 / 6.12 / 6.18（+ 需要的 androidNN 变体）
产物     susfs_guard_lkm-<kmi>.ko，与本模块现在的 8 个文件同名同路径
耗时     预计 30–60 分钟/次（拉内核头最慢）
```

## 下发与回退

```
module/lib/fork/<kmi>.ko      fork 版（Phase 2 起才有）
module/lib/<kmi>.ko           上游原版（保留，作为回退）
```

加载顺序：先试 fork 版 → 失败（符号预检不过 / insmod 非 0）自动回退原版，并在 `apply.log` 写明用了哪个。

## rebase 策略

- 上游发新版时：`git merge` 或重放 `patches/*.patch`，冲突只应出现在我们改过的四处
- 每个补丁都要有对应的离线测试（`tools/test_fork_*.sh`），rebase 后先跑测试再出包
- 任一补丁导致某 KMI 构建失败 → 该 KMI 先用原版，不阻塞整包发布

## Phase 计划

| Phase | 内容 | 状态 |
|---|---|---|
| 0 | vendor 源码 + 本文档 + 补丁规划 | ✅ 完成 |
| 1 | P1 补丁（`/proc/susfs_path` 增加 `add_loop`）+ shell 侧接线 + 离线测试 | ✅ 已实现（补丁 +54/-39，WSL 编译通过，`git apply` 干净）|
| 2 | DDK CI 产出 8 个 KMI，进 `module/lib/fork/`，带回退 | 待做 |
| 3 | 真机验证（6.6 + 一台 5.15/6.1）后默认启用 | 待做 |

## 真机结论（2026-11-28，设备 8e483448 / 6.6.77）

### 前四次崩溃的真正原因：不是模块，是实验方法

之前是「`rmmod` 掉正在运行的官方 SUSFS → 立刻 `insmod` 我们的」：`rmmod` 虽然返回 0，
但 KernelSU 侧的 hook 状态没有完整撤销，紧接着装载另一个同结构模块必然把内核打崩。

改成**换文件 + 重启、让 KSU 在开机时加载**后，同一个 .ko 一次加载成功：

```
susfs_insmod: init_module(4555032 bytes, 124 symbols absolutized, params "expose_proc=1")
susfs_insmod: OK: /sys/module/susfs_guard_lkm exists
[i] variant: GKI-LKM · version: v2.3.0
```

### 能加载的关键：`__versions` 节大小清零

CRC 是按「编译时内核」算的，跨内核必然不匹配（实测 6.6.66 与 6.6.77 的 `module_layout` CRC 就不同：
`0x4e276f37` vs `0x6500052f`）。上游官方 .ko 的做法是**保留 `__versions` 节但把大小设成 0**，
让内核遍历 0 次直接放行（只 taint）。照这个做之后加载正常。

### add_loop 真机验证（全部通过）

| 用例 | 结果 |
|---|---|
| `add_loop` 指向不存在的路径 | 立即建规则 `dev=0 ino=0 (pending)` |
| 创建目录后 | 4 秒内解析：`pending=0`、`passes=2 walks=1 last-rc=0` |
| 普通应用可见性（uid 10123） | 目录列表不可见 + `stat` ENOENT |
| root / shell（uid 0 / 2000） | 可见（`hide_from_apps=1` 符合设计） |
| `del` 删除 | rc=0，条目消失，应用恢复可见 |
| 普通 `add` 合法路径 | rc=0，隐藏立即生效 |
| 普通 `add` 不存在路径 | rc=1（**不会**变 pending，与 loop 语义严格区分） |

### 仍未解决

- 本次构建的目标是 `android15-6.6` 这一台设备；其它 KMI 仍需各自按同法构建（或继续用官方 .ko）
- `[ours: clear/del refuse it]` 标记：本构建下节点里所有规则都被标为「本模块所有」，
  导致 `ctl.sh status` 的 rules 计数为 0（计数故意排除 ours 项）。待查是 CLI 与节点两条下发路径的 `self_protect` 差异。

---

## 2026-11-28 深夜暂停：多 KMI fork 构建的中断点

### 已完成

| KMI | 产物 | 状态 |
|---|---|---|
| android15-6.6 | `_fork66/susfs_guard_lkm-android15-6.6-fork.ko` | ✅ 真机验证通过（add_loop 七项用例） |
| android14-6.1 | `_fork66/susfs_guard_lkm-android14-6.1-fork.ko` (7,044,072 B) | ✅ 编译产出，未真机验证 |

### 未完成（各有明确原因与已定位的解法）

- **5.10 ×2 / 5.15 ×2**：内核用 GCC 编成功；模块编译需要 GCC 兼容改动
  （`susfs_hooks.c` / `susfs_uname.c` 里的 `__visible` 已改为编译器条件宏 `SUSFS_VISIBLE`，
  最后一次重编正在跑时被叫停，重跑即可）
- **6.12 / 6.18**：内核编译失败 `redefinition of __gendwarfksyms_ptr_task_work_add`
  —— 新内核用 gendwarfksyms 自动为导出符号生成指针，与我们为 QEMU 测试加的 `EXPORT_SYMBOL` 冲突。
  **解法**：构建发行用 .ko 时不要加那 5 个 `EXPORT_SYMBOL`（只有 QEMU 测试才需要）。

### 重跑方式

```sh
# WSL 内
bash /mnt/d/aimod/_fix2a.sh          # 5.10/5.15：复用已编好的内核树，只重编模块（GCC）
# 6.12/6.18：改 _fixall.sh，去掉 _exp_any.py 调用后重跑
```

### 设备

跑的是 1.3.3 + android15-6.6 的 fork .ko（`integrity=ok`、`rules=16`），
按用户要求**不重启**；后续 UI/功能改动走「重装模块 + 改配置」。

### 历史：pre-BL QEMU 严格验证矩阵（2026-11-29）

以下为当时的 16 项结果。当前 module/lib/fork 已升级到后文的 BL 34 项候选；旧原字节、源码与清单保存在 docs/qemu-133/historical-snapshot.tar.gz。

上方“未完成/重跑方式”保留为历史记录；当前构建与验收以本节为准。
八份最终 stripped fork 产物已按原字节通过加载、pending→resolved、root 可见、
UID 10123 的 ENOENT 和目录隐藏共 16 项断言；已拷入 module/lib/fork，SHA 与测试输入一致。

| KMI | 编译器 | 严格 QEMU | 产物 SHA256 前 12 位 |
|---|---|---|---|
| android12-5.10 | GCC 13.3 | PASS 16/16 | 22b0d4235fb9 |
| android13-5.10 | Clang 18.1.3 | PASS 16/16 | 2dff93cbc789 |
| android13-5.15 | Clang 18.1.3 | PASS 16/16 | 23a3fdb8522d |
| android14-5.15 | Clang 18.1.3 | PASS 16/16 | a5c37e88b537 |
| android14-6.1 | Clang 18.1.3 | PASS 16/16 | ea98d7bf04bc |
| android15-6.6 | Clang 18.1.3 | PASS 16/16 | 4f34b5c9527e |
| android16-6.12 | Clang 18.1.3 | PASS 16/16 | 96ec5564fb3a |
| android17-6.18 | Clang 18.1.3 | PASS 16/16 | fd1243cac737 |

**根因与修复**：v1 kallsyms offsets 之前的链接对齐零字节被计入单调扫描长度。
android13-5.15 实际 141331 个符号被当成 141337 个，真实候选被排除，扩大扫描后误选布局。
P3 补丁依据相邻 relative_base/num_syms 还原真正起点，只丢弃已验证的零 padding，保留
真实 offset=0 符号。94 个主机边界用例覆盖奇偶符号数、零别名、padding、扫描尾偏差和损坏头。

android12-5.10 另有构建树配置漂移：实际 Image 是 GCC + KASAN_HW_TAGS，后续 .config
却变为 Clang + KASAN_GENERIC；模块因此引用 Image 不具备的 __asan_* 符号。
从 Image 内恢复原配置并 prepare 后测试通过，Image/vmlinux/Module.symvers 的 SHA 保持不变。
“GCC 会让 kallrecon 必然失效”的旧归因已撤回。

旧 harness 曾忽略普通 UID 检查失败和部分进程错误；旧四份 PASS 不当作本轮验收证据。
新 harness 有 8 项判定器自测，并以旧失败模块和非 ELF 输入做过真实负向控制，均明确返回失败。

**证据与边界**：详见 tools/qemu/README.md、docs/qemu-133/matrix.json 和各 KMI 的完整 serial.log、
inputs.json、源码/构建输入哈希。静态测试 loader 与发行动态 loader 不是同一二进制；
部分 fixture 内核含额外测试导出；本轮未操作手机，不宣称最终八份产物已获设备侧验收。
项目配置/加载生命周期审计另有待修项，QEMU PASS 不代表整个版本已获发布验收。

## 当前未发布候选：BL proc 视图实验

在前三份补丁上追加 0004-fork-features.patch，kernel_bl_hide 默认关闭。开启时只处理四个精确 BL 标量字段，全局影响 proc 输出；不改变真实 BL、属性或硬件证明。具体接口、失效条件和探针饱和限制见 docs/qemu-133-bl/README.md。

八版本全部通过 34 项断言（272 项），两个真实加载负例也被正确判失败。已逐文件核对源码清单、八份当前产物、两层 provenance 和新日志；0004 在独立旧源快照应用后与构建输入逐文件一致。历史 8×16 快照也单独复验通过。

这仍是 fixture 内核和静态 loader 结果，未证明厂商 ABI/CRC 或发行动态 loader 兼容。APatch 5.4 设备仅做只读 native SUSFS 查询，不用于本 BL 实验加载。旧 dist ZIP 未重打包，未提交或发布。

## 未发布候选：属性区重写层（spoof_prop）

`bl_hide` 的三路视图都建立在"每次读取现生成"的接口上（`cmdline_proc_show`、
`boot_config_proc_show`、`memory_read_from_buffer`）。属性走的是另一条路：bionic 直接
mmap `/dev/__properties__/<context>`，值只存在于页缓存里，proc 钩子看不到也改不到。

新增的 `spoof_prop` 层因此直接改写属性区页缓存：

- 目标属性：`ro.boot.verifiedbootstate`、`ro.boot.flash.locked`、`ro.boot.vbmeta.device_state`、
  `ro.boot.device_state`、`partition.{system,vendor,product,system_ext,odm}.verified`；
  可选对齐项 `ro.boot.vbmeta.digest`、`ro.build.version.security_patch`、
  `ro.vendor.build.security_patch`、`ro.product.{,vendor.,odm.}manufacturer`（不配置即不动）。
- **不推进属性 serial**：serial 是检测方拿来和系统镜像基线对比的计数器，改它本身就是痕迹；
  值在框架启动前改写，没有任何进程缓存过旧字符串。
- 记录校验：只有值槽是 NUL 结尾的可打印串、名字恰好在记录里出现时才写，避免改到属性 trie。
- 目标值来源：`config/prop_spoof.conf`（`key = value`，缺键 fail-open），也可被
  `/data/adb/blcompat/targets.conf` 覆盖，便于与证书替换层对齐。
- 接口：`/sys/module/susfs_guard_lkm/parameters/prop_spoof`（写 1 重新应用）、
  `prop_spoof_status`（记录数）。

验收状态：`spoof_prop.o` 与 `bl_hide.o` 在 5.4 与 6.x 树上编译无警告；
设备侧验证在 5.4 的 Mi 11 Ultra 上完成（duck detector 由 Danger 2 降到 Danger 0），
**但本轮 fork 产物尚未在对应 KMI 的真机上加载验证**，QEMU/编译通过不等于设备验收。

### 附：从快照构建时的软链接陷阱

`D:\kernel-src\android1*-src` 这类导出快照会把 git 软链接写成普通文本（内容为目标相对路径）。
内核源码里 `arch/arm64/tools/syscall_64.tbl` 就是软链接，退化成文本后 `scripts/syscalltbl.sh`
读到的是路径字符串，生成出只有 1 条 syscall 的 `unistd_64.h`，表现为 vdso 编译时报
`__NR_gettimeofday` 未定义。用 `tools/qemu/fix_symlinks.sh <tree>` 修复即可。
