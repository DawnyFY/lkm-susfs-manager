# 1.3.3 工作区审计（历史发现与后续收口）

> 当前修复验收见 [收口记录](audit-133/closure.md)：首轮 14 项及 APatch native 检测问题已修复。下文保留修复前发现、行号和证据时点，不表示缺陷仍存在。未发布，也未进行设备写入测试。

基线 HEAD：963c018d9ec47e293428bf2b0250e4b4a2ae7f9f。审计对象为有未提交修改的工作区，
不是该提交的原始源码。三项只读子审计分别检查加载生命周期、配置迁移、产物证据。
实现/构建/QEMU 由 Lead 直接完成；审计发现单独记录，未据此修改产品配置或加载逻辑。

## 已复核结论

加载与配置两项：4 P1、6 P2。以下十项均经 Lead 在独立副本重放行为验证；
Git Bash fixture 不等于 Android/toybox/SELinux 或真实内核时序测试。
产物证据审计追加 2 P1、2 P2，首轮共 6 P1、8 P2；证据与验收边界见文末。
后续 BL 实验和 APatch 设备审计属于新增范围，不与本快照混算。

| ID | 级别 | 位置 | 已确认行为 | 最小处理方向 |
|---|---|---|---|---|
| L1 | P1 | module/ctl.sh:478–489 | use_fork_lkm 开关写入目标是 CONFIG 目录，不是 config.ini；返回成功但值没变 | 修正写入路径，并验证写后值及错误状态 |
| L2 | P1 | module/load.sh:23；早退分支 | guard 在暂停/锁/已加载检查前累计次数；没有执行 insmod 的第三次调用也会生成 disable | 仅对真实加载尝试计数，跳过分支不累计失败 |
| C1 | P1 | module/common.sh:2584–2590 | 迁移旧 force_bl_unlocked 覆盖有效 state，双向冲突都复现 | 保持有效 state 优先；成功迁移后才删旧键 |
| C2 | P1 | module/ctl.sh:996–1014 | 备份失败后仍提交；随后某次 mv 失败会让回滚删除原有 config.ini/sus_path.txt | 首次替换前确认所有备份成功；独立记录原文件存在性，保留失败恢复材料 |
| L3 | P2 | module/ctl.sh:279–284 | fork 失败后实际加载 official，状态仍显示 fork；已加载时“下次 load 生效”提示也不准确 | 区分请求来源与实际加载来源，明确重载条件 |
| L4 | P2 | module/load.sh:268–289 | 注入 timeout/EEXIST 且 backend 已出现时仍重试 official，最终 rc=1、loaded=yes | 超时/失败后复查实际就绪状态，避免重复加载；真实时序待设备验证 |
| L5 | P2 | module/load.sh:263,275–288 | loading 标记在 official fallback 前删除，重试阶段标记缺失 | 标记覆盖整段生命周期，以统一清理出口移除 |
| C3 | P2 | module/ctl.sh:839–855,988–994；ConfigTab.vue:80–89,115–140 | get_bundle 回传旧保留键，配置页保存不调用 apply，所以真实读→保存流程仍被 reserved-key 校验挡住 | 编辑器读入前完成受锁保护且保留 state 优先级的迁移，继续保留通用写校验 |
| C4 | P2 | module/common.sh:2492–2494 | 文件末行无 LF 时追加默认键，把 auto_load=1 拼成 auto_load=1anonymous_stats=1 | 追加前补 LF；测试已有值逐字节保持 |
| C5 | P2 | ConfigTab.vue:83–84,115–133；module/ctl.sh:919–1038 | 旧快照保存静默撤销 set_stats 刚写入的 anonymous_stats=0 | 锁内版本/hash 校验或按职责字段增量写入；明确冲突处理 |

## Lead 行为证据

- [配置完整关键输出](audit-133/config-lead.txt)：state 0→1/1→0；末行拼接；真实 get_bundle→set_bundle 失败；旧快照把统计恢复为 1；备份+提交故障使两份旧文件消失。
- [加载完整关键输出](audit-133/loader-lead.txt)：开关假成功、fallback 来源误报、loaded=yes 但返回失败、三次无 insmod 的调用误禁用。
- 配置复核脚本保留在 D:/aimod/_audit-config-lead-BzI16L/{basic.sh,transactions.sh}；加载复核在 D:/aimod/_audit-loader-lead-Mnb3pT/run.sh。
- 故障注入仅改 fixture PATH 的 cp/mv 或加载 helper，保留真实 ctl/common/load 控制流程；不声称复现了具体 Android 文件系统故障或内核竞态。
- 前端实际保存链为 loadAll→get_bundle→buildConfig→set_bundle→refreshStatus；apply 在状态页独立触发。已核对源码与部署 bundle；未做浏览器全流程测试。

加载/配置复核时点 SHA256（后续 BL 接入改变了 common/ctl/apply；此处保留原复核快照，不冒充当前文件哈希）：

| 文件 | SHA256 |
|---|---|
| module/common.sh | bd076f9f5f1c7a720574d70a55bdba1fd3b68722af4a4720e1d2c9c487316d08 |
| module/ctl.sh | 0124f2ab6f8bfbf03a31b5990301f7e65599bff69a7a09838488958bc4551165 |
| module/load.sh | 875128886c0b1339d4b5431017a9bdc00c4108406b31bb6cbc94025b401619b1 |
| module/apply.sh | 2ab59cd20cba74be982af4828093b527df2da590ba1c51c8d836136c9e653611 |

## 测试覆盖与当前交付状态

已有 shell 测试通过不否定上述结果：缺失冲突 state、读写升级生命周期、末行无 LF、备份/恢复故障、旧快照和 guard 早退的行为断言。

此前 QEMU 问题已另行修复：八份最终 fork 候选都通过严格 16 断言；94 个 resolver 边界用例、
8 项 verifier 自测、两个真实负向 QEMU 控制均通过。docs/qemu-133 的输入 SHA 与 module/lib/fork
逐项相同。tools/qemu/check_evidence.py 检查源码、产物、provenance、harness 和完整日志；
后续 BL 源码改动使旧源码清单校验失败，旧证据不适用于新增 BL 功能，仍须重新构建并绑定。

QEMU 用静态源码 loader 与本地 fixture 内核，部分内核保留额外导出；没有覆盖发行动态 loader
或厂商真机差异。旧 dist ZIP 未重建，不代表当前候选。QEMU 成功不是整个版本的发布验收。

上述首轮三项审计没有提交、推送、发布或手机操作；后续 APatch 另有只读设备审计，未安装、加载或重启。该审计时点产品缺陷尚待修复，发布验收不通过；后续修复与验证结果以收口记录为准。

## 产物证据审计

已收齐并复核，完整记录见 [Lead 证据报告](audit-133/evidence-lead.md)。

| ID | 级别 | 位置 | 结论及处置方向 |
|---|---|---|---|
| E1 | P1 | tools/check_license_compliance.py:57–67 | 未登记二进制被放行；对包内二进制和清单执行双向覆盖检查 |
| E2 | P1 | tools/check_license_compliance.py:60–61 | 全路径键仍用后缀匹配；规范 ZIP 路径并要求精确、唯一匹配 |
| E3 | P2 | tools/qemu/build_fork.sh:11,18,25 | 构建副本与清单来源不同，存在竞态窗口；从冻结构建副本记录源码，尚无本次触发证据 |
| E4 | P2 | tools/qemu/check_evidence.py | 未显式指定 UTF-8；子审计 Windows GBK 环境失败，Lead 静态确认读取方式 |

pre-BL 验收时八份产物、provenance 与旧 QEMU 矩阵 8/8 一致；该快照已归档。当前 BL 候选使用独立的 qemu-133-bl 矩阵，历史 provenance 漂移已修正。
新增 APatch 只读审计另确认原生 SUSFS 查询成功仍因缺少 proc 节点被误判 none（common.sh:22–45）；其修复与真机功能验证待范围确认。

