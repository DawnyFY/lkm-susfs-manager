# Probe PID Guard — 内核模块源码

`module/lib/pid_guard/<kmi>/generic_pid_guard.ko` 的对应源码。GPL-2.0，随模块一起分发；
本目录即为 GPL-2.0 意义上「可获取的完整对应源码」。

## 文件

| 文件 | 说明 |
|---|---|
| `generic_pid_guard.c` | 唯一源文件（优先替换 `sys_call_table[__NR_getppid]` 函数指针 + O(1) 快速拒绝，零运行时 kprobe/kretprobe；不可用时自动回退 `kretprobe __arm64_sys_getppid`；未配置目标时不注册） |
| `generic_pid_guard.lds` | 链接脚本 |
| `Makefile` | `obj-m := generic_pid_guard.o` |
| `build_one.sh` | 在 DDK 容器里编一个 KMI：`TARGET=<kdir> OUTDIR=<kmi> bash build_one.sh` |
| `build_inside.sh` | 单次编译（默认 6.18，可用 `KDIR=` 覆盖） |

## 编译

推荐用固定 digest 的 DDK 批量构建并自动校验 `Module.symvers`：

```bash
bash tools/build_pid_guard_ddk.sh
```

## 产物

| KMI | 产物大小 | sha256 |
|---|---|---|
| android12-5.10 | 343,472 | `25a02d0201049fb12fd21104e33e3a473f3a3a3199833c2f4aeaf1ac5fb153ba` |
| android13-5.10 | 345,264 | `9c11465be6087d9821340154c978bdcde658e1bb05ae31ed27ca766b488beb1b` |
| android13-5.15 | 351,504 | `e421c152daa4e33450934b9a7c85eb146780143361a92b1bcccf63e951527bf2` |
| android14-5.15 | 359,008 | `b270ce54a73fbc71695a62f749433e1c98b70fa44d90ee71c7d3e9771c896b54` |
| android14-6.1 | 352,992 | `8b5d9d5fee60bb74e34eced1049d05b3f0f78953b08145244c9a9dd465d96c30` |
| android15-6.6 | 235,944 | `b5f2c97d704aff2c95e14824350e09da5270257141b3ca36e10fe203a1765975` |
| android16-6.12 | 249,800 | `dcbd3fb5d3c80b8cd29e059e1b48b097628bec01fcb63c75cea6f762888c1828` |
| android17-6.18 | 258,992 | `0149458d9e3665b60e97f0e7c4015243096dbe1adcdb20602d7c5432c0a52ebb` |

DDK 镜像标签：`android12-5.10-20260828` / `android13-5.10-20260828` / `android13-5.15-20260828` /
`android14-5.15-20260828` / `android14-6.1-20260828` / `android15-6.6-20260828` /
`android16-6.12-20260828` / `android17-6.18-20260828`。

## 安全相关约束（不要改回去）

- 五个参数均为 `module_param_string(..., 0440)`（`target_uids`、`target_comms`、`exclude_comms`、`backend_mode`、`backend`）：目标 UID/comm 清单与后端状态属于检测面信息，sysfs 不能对普通进程可读。
- 按全部 8 个精确 KMI 分别构建并打包至 `lib/pid_guard/<kmi>/generic_pid_guard.ko`，禁止按 minor 合并 `5.10`/`5.15`（`android13-5.10` 与 `android12-5.10` 的 `struct module` 布局不同，`android14-5.15` 与 `android13-5.15` 的 SCS/task_struct 布局不同）。
- 装载期执行 `pg_verify_task_layout()`（`copy_from_kernel_nofault` 校验 `current->real_cred == current->cred`、`uid/euid/fsuid == 0`、`comm` 合法 ASCII），不符立即拒绝加载；`fp` 后端额外校验 `__arm64_sys_getppid` 符号身份与 6.1+ kCFI typeid / 5.10–5.15 `.cfi_jt`，不匹配时自动回退 `kretprobe`。
- `backend_mode` 支持 `auto`（默认，全 KMI 优先 FP，不兼容自动回退 `kretprobe`）/ `fp` / `kretprobe`。`kretprobe` 路径在注册前会安全跟进 ARM64 LLVM-CFI 跳板桩（`[bti]; b <target>`）到真实函数体，避免直接在 BTI landing pad 上插 `BRK`。
- `parse_list()` / `pat_match()`：默认精确匹配 comm，只有显式尾部 `*` 才做前缀匹配；空前缀（含裸 `*`）被忽略。
- 未配置任何目标时（UID 段与 comm 都为空）保持 `idle`，不挂 `sys_call_table` 也不注册 kretprobe。
- 默认 `fp` 后端通过 fixmap + `stop_machine` 仅改写 `sys_call_table[__NR_getppid]`（及同地址的 compat 槽位）8 字节指针，不改内核 `.text`，初始化时临时 probe `kallsyms_lookup_name` 后立刻 `unregister_kprobe`，运行时零 kprobe/kretprobe；卸载时恢复指针并执行 `synchronize_rcu()` + `synchronize_rcu_tasks()`（回退 `msleep(50)`）排空在途调用。
- 仅在内核拒绝 FP 写入或缺少 BTI landing pad / 符号时自动回退到 `kretprobe` 后端（`backend=kretprobe`）。
- 所有未定义符号均为 GKI `Module.symvers` 导出符号，可继续由 `ksud insmod` / 系统 `insmod` 加载，不依赖 fork LKM。
