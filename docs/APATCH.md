# APatch 实验性支持

> **结论先行：APatch 仍是实验性路径，已完成基本验证。** 在小米 11U（Android 13 / 5.4.210-qgki / APatch 11289）上
> 用 `apd module install` 装好了 1.3.3：管理器识别、完整性校验（57/57）、无 SUSFS 后端时安全跳过（`apply_result=skipped`）
> 都符合预期。**未验收**：有 SUSFS 后端时的规则下发、开机阶段全链路、多机型差异。不建议用于生产/主力设备。

## 适用范围

- 内核由 KernelPatch / kpimg 接管；
- 内核没有内置 SUSFS，需要外挂 SUSFS LKM；
- 你接受实验性共存风险，并有恢复手段。

## 检测特征

只认运行态或可执行体：`pidof apd`、`/data/adb/apd`、`/data/adb/ap/bin/apd`。只有残留的 `/data/adb/ap` 目录或 `package_config` 不会触发 APatch 保护，避免换过管理器的设备被误拦。

## 默认策略

- APatch/KernelPatch 下**不自动加载** SUSFS LKM；
- 手动加载也会被拒绝；
- 需要时显式放行：

```sh
su -c "sh /data/adb/modules/susfs_allinone/ctl.sh allow_lkm"
# 取消
su -c "sh /data/adb/modules/susfs_allinone/ctl.sh disallow_lkm"
```

或 WebUI 状态页 APatch 卡片「放行 LKM / 取消放行」。

- 放行标记是独立文件 `config/allow_lkm_on_kernelpatch`，不在 `config.ini` 里；
- 检测到上次启动有 SUSFS 相关 panic/oops（pstore）时，自动加载暂停；
- 检测到 KernelPatch 时自动关闭与之重叠的 `avc_spoof`。

## 已验证什么

- **真机 APatch（小米 11U `8f1005ac` / Android 13 / 5.4.210-qgki / APatch 11289）**：
  - **安装**：`apd module install` 成功，走的是 APatch 自己的安装流程（`customize.sh` 打印「管理器: APatch 11289」）；
    内核 5.4.210 不在支持的 8 个 KMI 内，安装器如实报「未匹配内核」并写 `install_kmi.txt`，
    **没有硬套一个错误的 LKM**；
  - **完整性**：同步到运行目录后 `.cache.files` 57/57 一致，`integrity=ok`；
  - **管理器识别**：`root_manager=APatch`、`apatch_userland=1`、`kernelpatch=0`、`allow_lkm=0`、
    `coexist_mode=none`；
  - **无后端时的行为**：`susfs_kernel=none`、`lkm_source=none` → `ctl.sh apply` 返回非零，
    记 `apply_result=skipped`、`rules=0`、`apply_fails=0`——**没有把「什么都没做」报成成功**；
  - **脚本级**：在真机 mksh 上复核信号清理（EXIT/TERM）、锁 TTL 回收策略、
    `cfg_get`/`conf_get` 解析差异；
  - 该机另装有更早的 `susfs_lkm_54`（v1.0-gki54，当前 `enabled=false`、未加载），本次未启用。
- **QEMU GKI（6.6，kpimg d09）**：SUSFS LKM 可加载；规则隐藏/恢复可用。
- **模块级 APatch 路径（QEMU 模拟 `/data/adb/ap`）**：
  - 默认自动加载 → 跳过；
  - 手动加载 → 拒绝；
  - `ctl.sh allow_lkm` → 放行；
  - `load.sh manual` → 加载成功；
  - `apply.sh` → 规则生效；
  - 基线 / patched 各 14/14 断言通过。

## 未验证什么

- **有 SUSFS 后端时的规则下发**：11U 内核 5.4.210 无 `/proc/susfs_*`，apply 只能验证「安全跳过」；
  要验证真正下发，需先让该机的 `susfs_lkm_54` 提供节点（启用并重启，或手动 insmod）；
- 真机**开机阶段全链路**（post-fs-data → boot-completed 在 APatch 下的完整时序）；
- APatch 内核的 ABI / 符号 / CFI 差异在**多机型**上的复现（目前只有一台 11U）；
- WebUI APatch 卡片在真机上的显示与按钮交互（未在 11U 上操作过）；
- 长期稳定性、卸载/重载、跨版本升级路径。

## 风险

- 放行属于实验性操作，**可能 bootloop**；只在测试设备尝试。
- 不要与内置 SUSFS 或其他 SUSFS LKM 模块叠加。
- 放行前备份，确认可以禁用模块或恢复系统。

## 反馈 APatch 问题

请附：

- 设备型号、Android / 内核版本；
- KernelPatch/kpimg 版本；
- `ctl.sh status` 完整输出；
- `kernelpatch_kernel` / `allow_lkm` 状态；
- `load.log`、`apply.log`；
- 是否内核已内置 SUSFS。
