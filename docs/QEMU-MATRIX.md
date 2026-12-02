# 8 KMI QEMU 矩阵（属性层 + BL 隐藏）

日期：2026-12-02 · 执行环境：WSL2 Ubuntu 24.04 / qemu-system-aarch64 9.2 / clang 18.1.3 + gcc 13.3（仅 5.15）

## 方法

- 每个 KMI 用**自己的官方 GKI 基线树**的 `arch/arm64/boot/Image` 启动 QEMU
  （`-M virt,gic-version=2 -cpu cortex-a72 -smp 2 -m 2048`，`rdinit=/init`）。
- 模块为对应 KMI 的 `susfs_guard_lkm-<KMI>.ko`，由 `bin/susfs_insmod` 通过
  kallsyms 解析后 `init_module` 加载（未导出符号不依赖 `EXPORT_SYMBOL`）。
- **属性层**：initramfs 内构造假的 `/dev/__properties__/u:object_r:bootloader_prop:s0`
  （92 字节值槽 + 名字），写入 `prop_spoof.conf`，加载后 `echo 1 > prop_spoof`。
- **BL 隐藏**：`tools/qemu/bl/run.sh` 的 36 项断言（cmdline / bootconfig / device-tree 三路视图）。

## 结果

### 属性层（页缓存改写）

| KMI | 内核 | load_rc | CFI | oops | 改写记录 | 触发返回 |
|---|---|---|---|---|---|---|
| android12-5.10 | 5.10.272 | 0 | 0 | 0 | 2 | 正常 |
| android13-5.10 | 5.10.272 | 0 | 0 | 0 | 2 | 正常 |
| android13-5.15 | 5.15.223 | 0 | 0 | 0 | 2 | 正常 |
| android14-5.15 | 5.15.223 | 0 | 0 | 0 | 2 | 正常 |
| android14-6.1 | 6.1.182 | 0 | 0 | 0 | 2 | 正常 |
| android15-6.6 | 6.6.77-android15-…-4k | 0 | 0 | 0 | 2 | 正常 |
| android16-6.12 | 6.12.97-4k | 0 | 0 | 0 | 2 | 正常 |
| android17-6.18 | 6.18.39-4k | 0 | 0 | 0 | 2 | 正常 |

### BL 隐藏断言

8 个 KMI 全部 **PASS=36 / FAIL=0**。

## 这份矩阵能证明什么

- 同一份源码在 5.10 → 6.18 的官方 GKI 配置上都能编译、加载、解析符号；
- kCFI 相关的间接调用（`pagecache_get_page` / `filp_open` / `kernel_read` / `filp_close` /
  `__folio_put` / `__put_page`）在**开启 CFI 的 6.x 内核上不再触发 trap**；
- 属性层页缓存改写路径在各版本上都能跑通且不崩溃。

## 这份矩阵不能证明什么

- **不是真机验证**：QEMU 的属性区是构造的，记录数为 2 而不是真机的 9；
- **不代表同 KMI 的所有设备都兼容**：结构体布局、配置相关内联、厂商补丁差异仍在；
- 基线树的 `LOCALVERSION` 与量产 GKI 不一致（5.x 为空，显示 `5.10.272`），
  真机上必须依赖加载器的 vermagic 修正；
- 6.6 的真机结论来自另一份构建（`6.6.144-4k` 加载到 `6.6.77` 设备），只能说明同 KMI 跨小版本可行。

## 复现

```bash
bash tools/qemu/qemu_matrix8.sh     # 属性层
bash tools/qemu/bl_matrix8.sh       # BL 隐藏
bash tools/qemu/matrix_report.sh    # 解析串口日志出表
```
