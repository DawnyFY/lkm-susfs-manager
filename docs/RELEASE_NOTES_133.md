# LKM SUSFS管理器 v1.3.3

> 本地UI修复包：`dist/susfs_allinone-1.3.3-ui-fix.zip`，20,329,387 字节，SHA256 `7671d12d661d481b89e38cfd7292aff45371fe041a72e11c308f66e758afc1ed`。新包已包含fork/BL等配置入口及运行状态展示；111项前端测试、构建与ZIP内容/权限/manifest/license门禁通过。原ZIP被占用而保留，未发布、未重新安装。详见 [UI验收](audit-133/ui-closure.md) 与 [打包记录](audit-133/dist-package.json)。

> 1.3.3 是 fork 上游 LKM 的第一版：把 `/proc/susfs_path` 的 `add_loop` 打通，
> 让没有 `ksu_susfs` 的设备也能下发 loop 规则；另外补了配置补键与 dmesg 崩溃取证。

## 新增：`add_loop`（fork 补丁 P1）

上游 `/proc/susfs_path` 原本只接受 `add` / `del` / `clear`，而 loop 语义（路径稍后出现时自动隐藏）
只有 supercall 的 `CMD_SUSFS_ADD_SUS_PATH_LOOP` 能触发。1.3.3 给节点加了 `add_loop <path>`：

```sh
echo "add_loop /data/adb/modules/xxx" > /proc/susfs_path
```

内核侧只是把 supercall 里那段逻辑抽成 `sus_path_add_entry(pathname, allow_pending, self_protect)`，
再让节点解析器调用它（补丁 `source/upstream-lkm/patches/0001-proc-add-loop.patch`，+54/-39）。
shell 侧 `susfs_path_loop_node_add()` 已接入 apply：loop 规则按「ksu_susfs → 节点 add_loop → 退化成普通 sus_path」三级下发。

## 新增：配置补键

老配置缺的新键（例如 `susfs_log`）会在首次 apply 时按 `config.ini.default` 补齐：
只追加缺失项，用户已设的值不动、注释不抄、已有键不重复写。

## 新增：dmesg 崩溃取证

本模块所在的设备上 `pstore` 往往是空的（WARN 不落盘、panic 走 Qualcomm minidump），
所以开机与 apply 时会扫 `dmesg`，把 `cut here` / `Kernel panic` / `BUG:` 的上下文与调用栈存进
`state/crash_dmesg.txt`，可用 `ctl.sh crash_dmesg` 查看。

## 升级影响

- 新增配置键自动补齐，无需手动改配置
- loop 规则在旧内核（未打补丁的 LKM）上仍然退化成普通 sus_path，不会报失败
- 1.3.2 的 AVC 默认值、节点权限、上游 LKM 同步等行为保持不变

历史 ZIP（打包前版本，已另存备份，不包含本轮修复）：20,271,610 B / `f3bc3fda5c869ab06585d091c3707f88838cbe0cbcbcbf3da2c357ae7881cb9d` / manifest `33ac15dd…`（68 文件）


## 历史验证：pre-BL QEMU 与 kallrecon

- 修复 v1 符号表前导 padding 导致的 5.10/5.15 符号恢复失败。
- 当时八份 pre-BL fork 候选均通过严格 QEMU 16 项断言；真实负向控制也被正确判失败。
- 证据与适用边界见 `docs/qemu-133/`、`tools/qemu/README.md`。
- 此阶段曾发现独立审计缺陷；后续修复见下节。旧 ZIP 不代表当前工作树。

## 当前未发布修复：BL、APatch 与审计收口

- 新增可选 kernel_bl_hide，默认 0；开启后全局处理四个 proc BL 字段，停用后新读取恢复，不改变真实 BL/属性/硬件证明。
- 八份当前 fork 候选通过 34 项严格断言，共 272 项；两个真实加载负例、源码/产物/provenance/日志绑定检查通过。
- 修复加载、配置与证据门禁的首轮 14 项发现，以及 APatch native 检测误判；审阅中发现的重复释放锁也已修复并补齐八条出口回归。
- Lead 独立重跑 31 套模块回归、21 个 QEMU 主机测试和 20 个 license 测试全部通过；临时包 68 文件门禁无缺项。
- Mi 11 Ultra APatch 只读实机检测返回 builtin/ready；未安装、加载或重启。该 5.4 设备不用于 BL kretprobe 验证。
- 完整收口见 [audit-133/closure.md](audit-133/closure.md)，BL 证据及限制见 [qemu-133-bl/README.md](qemu-133-bl/README.md)。
- 已按用户要求本地重建 dist ZIP；未提交、推送或发布。
