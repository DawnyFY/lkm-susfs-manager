# LKM SUSFS管理器 v1.3.3

> 产物 20,366,075 B / `40a3a22523d7cba9502f67a9cb66e35747c0dd4173a77e8a9ba9e3635e24a973` / manifest `040ef68c…`（68 文件）

1.3.3 是第一次**把自研 fork LKM 作为发布形态**的版本：8 个 KMI 全带 fork 模块，
并新增内核侧 BL 视图隐藏与属性区重写。同期把前后端审计发现的一批「静默失败」修掉。

## 内核 / fork LKM

- **fork 模块覆盖 8 个 KMI**（12-5.10 / 13-5.10 / 13-5.15 / 14-5.15 / 14-6.1 / 15-6.6 / 16-6.12 / 17-6.18），
  符号清单随之重算，8 份均「缺=0 多=0」。
- **BL 视图隐藏（`kernel_bl_hide`）**：`/proc/cmdline`、`/proc/bootconfig` 走 seq_file 改写，
  `/proc/device-tree` 走 `memory_read_from_buffer` 等长改写；`kernel_bl_hide_status` 增加 `devicetree=` 字段。
- **修复 device-tree 改写破坏截断值**：当 `read()` 窗口把一个值切成两半时，旧实现会把它当完整值处理，
  左移后尾部补空格（实测 `androidboot.flash.locked=unlo` → `=1   `）。现要求窗口内必须见到值终止符，
  否则放弃改写。该逻辑抽成 `bl_hide_dt.h`，由宿主机单测覆盖并接入 CI。
- **属性区重写（`spoof_prop`）**：按页缓存重写 `ro.boot.*` / `partition.*.verified`，不推进 serial，
  与 `kernel_bl_hide` 互补；模块侧新增 `prop_spoof` 配置键与 `config/prop_spoof.conf` 覆盖文件。

## 模块 / 后端

- **自禁用不再报成功**：加载守卫判定失败时写 `disable` 并返回 1，调用处原来却是 `|| exit 0`，
  导致 ctl/apply/action 全线报「完成」而内核里什么都没加载。
- **`timeout` 打断后的清理**：`load.sh` 只有 EXIT trap，补 HUP/INT/TERM 幂等清理，
  避免残留 `state/loading`（会让 apply 在 10 分钟内一律 exit 3）与 `load.lock`。
- **锁回收不再驱逐存活持有者**：真机复现「持有者 pid 仍存活、锁龄刚过 TTL 就被抢走」，
  改为存活持有者只按 4×TTL 兜底，其余情形（已死 / 跨 boot / pid 不可判定）立即回收。
- **apply 的「最多等 10 秒」名副其实**：原来单次 `lock_acquire` 默认要转 40 个刻度（真机实测约 6 s），
  20 轮叠加约 130 s。改为固定 deadline，真机实测 11 s。
- **`get_bundle` 不再吞编码错误**（`base64|tr` 走管道，失败仍返回 0 且吐半截响应）；
  **保存失败不再假报成功**（`mv` 与 `disable_autoload` 标记同步失败均非零退出）；
  **已知布尔键校验值域**（`auto_load=garbage` 曾经能写进去）；
  **`cfg_get` 与 `cfg_load` 对行内注释的解析统一**（TAB 与空格一视同仁）。
- **`get_config` 在全新安装上自愈**（只有 `config.ini.default` 时不再 rc=1 空输出）。
- **`status` 字段按证据推导**：`abi_match` / `effect_verified` 从 1.2.2 起是写死的占位值，
  现按「LKM 是否驻留」「模块自报的效果计数」推导，拿不到证据就仍报未验证。
- **卸载走 `rmmod`**：`uninstall.sh` 用的 `ksud unload_module` 在真机上不存在，
  失败被 `|| true` 吞掉，导致卸载后 `generic_pid_guard` 仍驻留。

## WebUI

- **向导的「应用并完成」真的会 apply**（此前只写 config.ini，规则一条都没下发）。
- **缺键不再被写成 0**：设备上缺某个布尔键时被当成「用户关掉了」，保存一次就会关掉
  `auto_load` / `hide_sus_mnts` / `skip_detection_paths` 三个默认开启项。默认值表已与 `config.ini.default` 对齐。
- **行内注释解析与后端一致**（`auto_load=1 # off` 不再显示为关、保存时也不再把 0 写回去）。
- **损坏的配置响应不再被当成空配置**（缺段 / 重复段 / 坏 base64 一律报错，合法空段仍接受）。
- **串行队列真正串行**（旧实现把独立并发调用当嵌套直接放行）；日志清理后不再卡「处理中」。
- **顶部徽章与真实状态一致**：`apply_result=failed`、完整性异常、守卫暂停自动加载不再显示「运行中」。
- **PID 页统计网格末格整行铺满**（7 个格子导致末位留空洞），「命中进程」与「目标 comm」标签区分。

## 门禁与工具

- manifest 覆盖范围收敛为「随包发布且运行期不变」的文件：`config.ini` / 规则 `*.txt` /
  `pid_guard.conf` / `module.prop` / `state/` 不再参与，避免正常使用被误判为篡改；
  `config.ini.default` 等随包默认值仍在校验内。
- `check_zip` 增加真正的 JS 语法校验（`node --check`；无 node 时优先借 Windows 的 node.exe，
  都没有则失败而不是打印 SKIP 算通过）。
- 按名字选包的三处 glob 歧义修复：`check_release_notes` / `update_artifact_triple` / `sync_notes_numbers`，
  避免 `1.3.3-ui-fix.zip` 排在 `1.3.3.zip` 前面被误用。
- CRLF 检查覆盖 `.default/.ini/.conf`；归档的串口日志统一去 CR。
- CI 按脚本 shebang 选解释器（此前 8 个 bash 用例在 dash 上直接失败）。

## 验证

- 离线 shell 套件 **73 通过 / 0 失败 / 3 跳过**；WebUI **19 文件 171 项** 全通过 + `vue-tsc` 通过。
- QEMU 矩阵：8 个 KMI × 16 项断言 **全 PASS**（证据见 `docs/qemu-matrix-134/`）。
- 15U 真机（6.6.77 / KSU）：fork 模块 `resolved 126/126` 加载成功，`integrity=ok`、`apply rc=0`、规则 16 条。
- 出包门禁 7/7 通过。

## 已知限制

- 除 6.6 外的 7 个 KMI 只有 QEMU 证据，没有真机加载记录；QEMU 是本机测试内核，不等于厂商 GKI ABI 验收。
- 内核侧两处仍停在静态推断：`memory_read_from_buffer` 的改写范围、`or_buf_replace` 忽略 `m->from`。
- `abi_match=ok` 表示「模块已被内核接受并驻留」，不等于功能全量验证。
