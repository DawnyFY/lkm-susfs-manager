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
| 5.10 | 320,320 | `f1d955ae0bf7a95a7775cba4d0cd8c2654e00b80462815d5a3b2112f8dc193cb` |
| 5.15 | 328,440 | `6ad7ae6b85b5e949adc6dd6a5e6272e11b7e22e100d70146cb6d29f010facbd6` |
| 6.1 | 321,240 | `8c3d576a0c613a06765fc1329bee823d89bb978c13c80999e5058d1bd844ad83` |
| 6.6 | 217,176 | `cb4bebce15651466eab3200b24e172e3b4549be9e55ea7f1b30906f794be0678` |
| 6.12 | 231,504 | `24a0948ae0b8a8e7e2efa0ef36ad7d1d22be40bb3d331eb634afa03f2e9a5565` |
| 6.18 | 242,432 | `7ee448f3f1b5e8080b47ae8725c8d19ef7adb0844c5549f27c06111b06c5ea6b` |

DDK 镜像标签：`android12-5.10-20260828` / `android13-5.15-20260828` / `android14-6.1-20260828` /
`android15-6.6-20260828` / `android16-6.12-20260828` / `android17-6.18-20260828`。

## 安全相关约束（不要改回去）

- 四个参数均为 `module_param_string(..., 0440)`（`target_uids`、`target_comms`、`exclude_comms`、`backend`）：目标 UID/comm 清单与后端状态属于检测面信息，sysfs 不能对普通进程可读。
- `parse_list()` / `pat_match()`：默认精确匹配 comm，只有显式尾部 `*` 才做前缀匹配；空前缀（含裸 `*`）被忽略。
- 未配置任何目标时（UID 段与 comm 都为空）保持 `idle`，不挂 `sys_call_table` 也不注册 kretprobe。
- 默认 `fp` 后端通过 fixmap + `stop_machine` 仅改写 `sys_call_table[__NR_getppid]`（及同地址的 compat 槽位）8 字节指针，不改内核 `.text`，初始化时临时 probe `kallsyms_lookup_name` 后立刻 `unregister_kprobe`，运行时零 kprobe/kretprobe；卸载时恢复指针并执行 `synchronize_rcu()` + `synchronize_rcu_tasks()`（回退 `msleep(50)`）排空在途调用。
- 仅在内核拒绝 FP 写入或缺少 BTI landing pad / 符号时自动回退到 `kretprobe` 后端（`backend=kretprobe`）。
- 所有未定义符号均为 GKI `Module.symvers` 导出符号，可继续由 `ksud insmod` / 系统 `insmod` 加载，不依赖 fork LKM。
