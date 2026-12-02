# 1.3.3 未发布工作树：修复验收收口

> 后续打包更新：用户要求后已重建 dist ZIP，原 ZIP 已另存备份。以下“未重建”描述保留验收时点状态；当前包与完整校验结果见 [dist-package.json](dist-package.json)。未进行发布或设备操作。

## 结论

首轮 14 项发现（6 P1、8 P2）和额外 native SUSFS false-negative 已修复并通过 Lead 独立验收。BL proc 视图实验已完成八版本 fixture 验证，默认关闭，official 默认和可选 fork 路径保留。这是工作树验收，不是发行版或厂商设备兼容性认证。

## 逐项处理

| 项目 | 最终处理与验证 |
| --- | --- |
| L1 | fork 开关写 config.ini，受锁保护并校验写后值。 |
| L2 | 仅在实际插入尝试前计数；paused/loaded/locked/native 连续调用不消耗次数。 |
| L3 | 请求与实际来源分开；official fallback 正确报告；timeout/EEXIST 后来源不确定时为 unknown。 |
| L4 | 失败/超时后复查后端，已就绪时不再次插入。真实厂商内核竞态仍未执行。 |
| L5 | loading 标记覆盖 fallback 和整个加载流程，由 EXIT 统一清理。 |
| C1 | 有效 force_bl_unlocked state 优先；迁移持久化失败保留旧配置。 |
| C2 | 提交前验证全部备份；回滚按原文件存在性恢复，失败保留恢复材料。 |
| C3 | get_config/get_bundle 先在锁内迁移保留键；真实读→保存回归通过。 |
| C4 | 缺少末尾 LF 时补换行再追加，已有值字节保持。 |
| C5 | 通用 config/bundle 保存保留锁内实时 anonymous_stats；显式偏好仍走 set_stats。Wizard/About 既有调用已符合此契约，未改 UI 或生成资源。 |
| E1/E2 | native 资产双向覆盖、规范唯一路径和重复/冲突输入检查；两层 hash 与六份 PID Guard 登记完整。 |
| E3/E4 | 构建冻结输入后绑定清单；读取证据显式 UTF-8；原矩阵与新 BL 矩阵分开。 |
| APatch native | 取消必须存在 fork proc 节点的错误前提，验证真实 version 与 variant/features 握手；空输出/echo/半握手等负例通过。 |
| BL | 配置固定键加载、apply、requested/status 与默认关闭覆盖；四个精确字段的全局 proc 输出改写，禁用后新读取恢复。 |

Lead 额外发现 set_config 显式释放 + EXIT trap 重复释放锁：确定性复现会删除下一写入者尚未发布 pid 的目录。已回派第 2 次修复，统一由 EXIT 清理；成功、六种已持锁错误、获取锁失败共八条路径独立回归通过。成功/已持锁错误均释放一次并保留后继锁；获取失败释放零次。

## 独立验证与证据

- 模块：31 套 shell 回归全部 exit=0，含配置、加载、APatch、BL、状态、锁、迁移及 WebUI 配置合并；见 module-host-acceptance.log。
- QEMU 主机：21 个测试通过，见 qemu-host-acceptance.txt。
- License：20 个测试通过，见 license-host-acceptance.txt。
- 内核运行：8×34 项严格断言和两个真实加载负例通过；见 ../qemu-133-bl/README.md。
- 历史 pre-BL：匹配旧源码/八份产物的归档解包后重新通过 8×16 断言的证据检查；旧结果未冒充新 BL 结果。
- 补丁：0004 在独立旧源副本应用后，与新构建输入逐文件一致；当前八份 fork、源码清单、两层 provenance 和完整日志绑定检查通过。
- 临时包：68 个文件，license gaps=[]，只做主机门禁后删除临时 ZIP。git diff --check 通过；见 package-result.json。

## APatch 实机覆盖

唯一操作设备是 Mi 11 Ultra / 8f1005ac。5.4.302 内核，helper 返回 v2.1.0 / GKI / 九项特征。原生查询和缺少 LKM 标记的现象均再次只读确认。

将当前 common.sh 的四个检测函数原样经 ADB 标准输入执行，只把 helper 路径固定到已确认的原生二进制；返回 backend=builtin、ready=1、exit=0。脚本与结果分别为 apatch-native-fixed-readonly.sh/json，结果记录的 common.sh SHA256 与最终文件一致。没有 source 整份脚本、安装模块、写配置、加载/卸载 LKM、setprop 或重启。apd 存在本身不证明 KernelPatch 注入状态。

该 5.4 设备缺少 KPROBES，且本项目未交付 5.4 fork，未用于 BL 实验加载。小米 15 Ultra 仅被提出供下一轮测试，本轮未切换或操作。

## 适用边界与交付状态

- QEMU 使用 fixture 内核、静态 loader，并处理 debug/__versions；不证明 Android 动态 loader、厂商 ABI/CRC 或 attestation 兼容性。
- BL 只改四个 proc 标量的显示；不修改真实锁状态、属性或硬件证明，不耦合 force_bl_unlocked。kretprobe 饱和漏采可能暴露原始值；missed 计数可观测。
- APatch 证明的是原生只读检测；安装、写入、启停、重载和实机 BL 生命周期尚未执行。
- 旧 dist/susfs_allinone-1.3.3.zip 未重建、不含这些修复；实际 SHA256 为 f3bc3fda5c869ab06585d091c3707f88838cbe0cbcbcbf3da2c357ae7881cb9d。未提交、推送或发布。
- 本轮模块修复 run2/3，证据与许可门禁修复各 run1/3；均经 Lead 复核。相关子智能体使用 openai/gpt-6-astra，本会话未记录模型路由白名单。

本轮发现的实现缺陷均已修复并重验；以上未执行项目是验证边界，不记作已通过。
