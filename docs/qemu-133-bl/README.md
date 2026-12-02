# BL proc 视图实验：八版本验收

状态：未发布的工作树候选，8/8 构建成功；每个内核 34 项严格断言通过，共 272 项。两项真实加载负例均被正确判失败。当前 module/lib/fork 中的八份文件与本目录 matrix.json、provenance 两层哈希及对应源码清单一致。

## 行为边界

- kernel_bl_hide 默认 0，仅属于可选 fork LKM；官方 SUSFS + shell 默认路径保持不变。
- 开启后只改写 /proc/cmdline 和存在时的 /proc/bootconfig 回调输出中的四个精确标量键：androidboot.verifiedbootstate=green、androidboot.flash.locked=1、androidboot.vbmeta.device_state=locked、androidboot.device_state=locked。未知键、数组及异常格式保留。
- 全局生效，不按 UID 过滤。QEMU 验证了 root 与非特权 UID 的读取结果，以及非特权写参数失败；这不是 Android APK/框架实机测试。
- 关闭后新读取恢复原始完整字符串；不修改内核原始命令行缓冲区。已有 seq_file 缓存不作为即时恢复保证。
- 实际 BL 状态、TEE/KeyMint 硬件证明、Android 属性和 force_bl_unlocked 的独立语义保持不变。
- 依赖 CONFIG_KRETPROBES 和对应 proc-show 符号。探针注册失败时保持关闭；部分注册有回滚。首次失败后重试及卸载清理另有实际生产 C 源码加主机 stub 的回归。
- 每个 kretprobe 的 maxactive=256；状态暴露 missed 计数。饱和时可能出现未改写读取，因此本实验不是不可观测或零泄漏保证。

## 运行覆盖

| KMI | 构建 | 断言 |
|---|---|---:|
| android12-5.10 | PASS | 34 |
| android13-5.10 | PASS | 34 |
| android13-5.15 | PASS | 34 |
| android14-5.15 | PASS | 34 |
| android14-6.1 | PASS | 34 |
| android15-6.6 | PASS | 34 |
| android16-6.12 | PASS | 34 |
| android17-6.18 | PASS | 34 |

新增验证包括四个字段的 cmdline/bootconfig 映射、100 次重复读取、四个并发 reader 各 100 次、八次开关循环、未知键保留、完整字符串恢复、重新启用和启用状态下卸载。保留此前 16 项加载/功能/卸载基线。

negative-original515 使用保留的旧失败产物原字节；negative-invalid 使用保留的无效模块原字节。二者重新运行当前 BL harness，均出现 FAIL loader 和 RESULT=FAIL，runner exit=1。负例的 inputs.json 保留独立输入哈希，不借用旧日志冒充新执行。

## 复验

在仓库根目录运行：

```sh
python3 tools/qemu/check_evidence.py --evidence docs/qemu-133-bl --schema bl-v1
python3 -B -m unittest discover -s tools/qemu -p "test_*.py" -v
python3 -B tools/test_license_compliance.py
```

源码清单在 make 前从冻结输入生成，执行 pre-inventory/copy/frozen-inventory/post-inventory 一致性检查；这是有界检查，不是原子文件系统快照。每次构建独立目录，最多两路、每路 12 线程。逐版本保存 build.env、build.log、inputs.sha256、source.sha256、完整 serial.log、qemu.exit、inputs.json、verdict 和 bootconfig fixture。

源补丁为 source/upstream-lkm/patches/0004-experimental-bl-proc-view.patch；已在独立的 pre-BL 源快照应用，并逐文件核对与构建输入完全一致。

## 历史结果与限制

旧 docs/qemu-133/ 的 8×16 日志保留为历史结果。historical-snapshot.tar.gz 位于该旧目录，含匹配的旧源码、八份旧产物和 provenance；解包后可向 checker 指定 --source-root、--module-root、--provenance 验证旧记录。默认 checker 仍选择 legacy-v1，当前 BL 工作树应使用上面的显式命令。

本轮仍使用本地 fixture 内核和静态 AArch64 源码 loader；保留但清空 __versions 节、strip-debug。QEMU 成功不代表发行动态 Android loader、厂商 ABI/CRC 或真实设备加载兼容性。APatch 测试设备为 5.4 内核且未启用 KPROBES，本轮仅复验其 native SUSFS 查询；未加载本实验。未提交、未发布、未安装或重启设备。
