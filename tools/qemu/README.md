# QEMU 内核侧回归测试

当前工作树使用 **BL 34 项 harness**：运行 `tools/qemu/bl/run.sh`（另需 `BOOTCONFIG_TOOL`），证据在 `docs/qemu-133-bl/`。下方原始 16 项流程仍可做独立基线回归，但不代替当前 BL 验收。完整结果与限制见 `docs/qemu-133-bl/README.md`。

此工具测试 arm64 fork LKM 的实际加载、缺失路径 add_loop 重试及 UID 10123 的隐藏行为。
它是本地测试内核上的验证，不等价于各厂商设备/GKI ABI 或 Android 发布 loader 的验收。

## 运行（Linux / WSL）

依赖：bash、Python 3.11+、aarch64-linux-gnu-gcc/strip/readelf、QEMU、cpio、gzip、timeout。

```sh
KDIR=/path/to/built/kernel \
MODULE_KO=/path/to/exact/release-candidate.ko \
LOADER=/path/to/static-arm64-susfs_insmod \
WORK=/path/to/evidence \
bash tools/qemu/run.sh
```

- KDIR 必须已有 arch/arm64/boot/Image；每次运行保留独立 run.XXXXXX 目录。
- MODULE_KO 按原字节复制到 initramfs，并校验 SHA256；测试过程不修改待测文件。
- LOADER 必须是静态 AArch64 ELF。发布包内 module/bin/susfs_insmod 依赖
  /system/bin/linker64，因此不得直接当作无 Android 用户空间的 initramfs loader。
- CC/READELF/QEMU 可指定对应工具的可执行文件路径；TIMEOUT 默认 120 秒。
- 每次保留 inputs.json、完整 serial.log、qemu.exit、verdict.txt、initramfs 和原始输入副本。
- QEMU 的退出码、完整 guest 断言、内核异常共同决定结果；stdout 的最后一行不是唯一依据。

静态 loader 可从上游 freestanding susfs_insmod.c 重建：

```sh
aarch64-linux-gnu-gcc -static -nostdlib -fno-builtin -fno-stack-protector \
  -O2 -Wl,-e,_start -o loader /path/to/tools/susfs_insmod.c
sha256sum /path/to/tools/susfs_insmod.c loader > loader-build.sha256
```

这验证源码的符号修复/加载流程，**不声称测试的是发布包动态 loader 的同一二进制**。
本轮测试使用本地上游检出 484562df2012c051954d0033a91d76fbe45d2cca 中的 loader 源码；
模块 vendored 基线则是 v2.4.0-r9，二者须分别记录，不得混写来源。
已有测试内核中部分保留 init_mm、__set_fixmap、copy_to_kernel_nofault、task_work_add、
saved_boot_config 的临时导出；测试清单中的内核哈希标识具体 fixture。
因此通过结果不单独证明“未导出这些符号的生产内核”上的用户态重定位行为。

## 16 项强断言

1. proc/sysfs/tmpfs 与必要设备节点建立成功。
2. loader 退出 0，模块存在，控制节点存在。
3. 创建可访问的对照目录；待隐藏路径最初返回 ENOENT。
4. add_loop 写入成功，目标尚不存在时明确出现 pending 条目。
5. 创建目标目录后，15 秒内转为 resolved。
6. root 仍能访问目标并在目录列表看到它。
7. 子进程确实成为 UID/GID 10123；对照目录仍可访问和列出。
8. 目标 access() 返回 -1 且 errno==ENOENT，目录项被隐藏。
9. 子进程检查结果正确传回父进程，再输出唯一最终 PASS。

这些行为展开成 verifier 中 16 个具名断言。EACCES、目录读取失败、setuid 失败、
超时、内核 panic/Oops/BUG/KASAN/BPF 无效元数据及缺少断言都判失败。
旧脚本把任意访问失败当成 ENOENT、子进程总返回 0 的结果不得作为新验收依据。

## 重建 fork 候选

```sh
TOOLCHAIN=clang JOBS=12 bash tools/qemu/build_fork.sh KMI KERNEL_TREE OUTPUT_ROOT
# android12-5.10 当前测试 Image 由 GCC 构建，应使用对应 GCC 配置和 TOOLCHAIN=gcc。
```

保留源码副本、编译日志、源码 SHA 清单、Image/vmlinux/config/Module.symvers/产物 SHA。
产物按现有约定清空 __versions 的节大小（保留该节），再 strip-debug；这会移除 CRC 检查，
不是跨厂商 ABI 兼容证明。应先测最终 stripped 字节，再拷贝到发行目录，避免“测 A 发 B”。
每批最多两个构建，建议每个 JOBS=12。

**配置必须与 Image 对应。** 特别是 android12-5.10 曾留下“Image 是 GCC + KASAN_HW_TAGS，
.config 已被另一轮改成 Clang + KASAN_GENERIC”的混合状态；由此生成的模块引用了 Image
没有的 __asan_* 符号。可用 scripts/extract-ikconfig Image 导出实际配置，备份当前配置，
恢复并以相同编译器执行 olddefconfig prepare modules_prepare；保留 Image/vmlinux/Module.symvers
哈希不变的证据。不要通过删去错误日志或忽略 loader 返回码绕过问题。

## 本地自测

```sh
python3 tools/qemu/test_v1_padding.py   # 编译实际恢复函数：94 个边界/损坏用例，ASan+UBSan
python3 tools/qemu/test_harness.py      # 8 项验证器测试，含缺失断言/超时/内核异常/旧假阳性
python3 tools/qemu/check_evidence.py --evidence docs/qemu-133-bl --schema bl-v1    # 当前 BL 源码/产物/来源声明/完整日志绑定
```

还应以已知失败旧模块和非 ELF 输入执行真实 QEMU 负向测试，要求 runner 非零退出、
FAIL loader 和最终 FAIL 同时出现，而不是只检查文本匹配。

## 复验历史 pre-BL 8×16 快照

旧日志不改写成新结果。使用已保留的精确旧源码、产物与清单：

```sh
snapshot=$(mktemp -d)
tar -xzf docs/qemu-133/historical-snapshot.tar.gz -C "$snapshot"
python3 tools/qemu/check_evidence.py --evidence docs/qemu-133 --schema legacy-v1 \
  --source-root "$snapshot/source" --module-root "$snapshot/module" \
  --provenance "$snapshot/provenance.json"
```
