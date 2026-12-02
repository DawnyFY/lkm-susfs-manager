# UI-133：配置入口与状态展示补齐

## 已验收

- 配置新增 use_fork_lkm、kernel_bl_hide（均默认关闭且互不绑定）、watchdog_minutes、susfs_log、manager_name。
- fork 只保存选择，不热切换；内核 BL 隐藏只改变全局 proc 展示，与真实 BL、硬件证明、独立 force_bl_unlocked 无关。
- 状态区分请求/实际 LKM、BL 请求/原始运行报告、自动加载配置/守卫暂停；增加确认式恢复。
- 增加折叠诊断和固定命令 loadstatus/doctor/compat 的原始结果。
- 加载并应用只调用 ctl load 一次，保留失败及部分成功结果。
- 中英词典及翻译模板同步；原有规则、未知配置和匿名统计保存行为保留。

## 范围决定

新增入口均复用现有后端契约。force_bl_unlocked、KernelPatch 放行、enable/crash_ack 保持 CLI-only；兼容保留键 skip_legit_mounts 不增加无效开关。无后端/内核改动。

## 独立验收证据

- 13 个测试文件、111 测试通过（新增55，其中42为实际挂载组件测试）；类型检查、标准构建脚本通过。
- 同一390×844、cool/light、本地模拟数据的 Status 前后截图已留存；after console无错误。示例 none 是模拟未知取证值，不是手机崩溃报告。
- 浏览器点击因会话审批关闭被拦，未绕过；Config、Sheet交互采用组件测试，未声称完整浏览器点击或真机验收。
- Vite 既有 polyfillModulePreload 弃用提示不影响构建，未扩展修改构建配置。
- 包含新构建WebUI的ZIP已通过70项内容/CRC、56条manifest、权限及license验证；此前8组BL QEMU证据和2个负控制重新检查通过（不是重跑内核）。
- 详见 ui-host-acceptance.log、ui-package-acceptance.log、ui-review.json、dist-package.json。

## 交付

包：`dist/susfs_allinone-1.3.3-ui-fix.zip`

大小：20329387 字节

SHA256：`7671d12d661d481b89e38cfd7292aff45371fe041a72e11c308f66e758afc1ed`

原ZIP的WSL覆盖遇到EACCES，原生无写入r+探测为EBUSY；这是文件占用证据，未修改ACL或终止占用程序。修复包另存独立文件名，原ZIP哈希保持a56fc82021f9227e97b4f086459049817b8d84e375a374f7347c830da5a0be97。

本轮没有重新安装到手机、重启、重载LKM、提交或推送。子任务使用现有openai路由；会话未记录子模型allowlist，未宣称按任务授权路由。
