# 上游 LKM 源码（vendored）

| 项 | 值 |
|---|---|
| 上游仓库 | https://github.com/inforcqb/susfs4ksu-for-lkm |
| tag | `v2.4.0-r8` |
| commit | `46db2bb` |
| 获取方式 | `gh api repos/inforcqb/susfs4ksu-for-lkm/tarball/v2.4.0-r8` |
| tarball sha256 | `2cb73ddfd5b72c56e684e31bf859d7ca399e343844e0e1e77013d0dc592ee50a` |
| 落地日期 | 2026-12-19 |
| 许可 | GPL-2.0（见同目录 LICENSE） |
| 文件数 | kernel/ 共 255 个文件（上游 246 个 + 本项目 9 个新增特性文件）+ LICENSE + PROC_INTERFACES.md + VENDORED.md + patches/ 4 份 |

## 与上游的差异

本目录以表中上游 `v2.4.0-r8` 为基线，统一为 LF 换行，并应用以下本地补丁：

1. `patches/0001-proc-add-loop.patch`：`/proc/susfs_path` 增加 `add_loop <path>`，与 supercall 共用 `sus_path_add_entry()`，按 r8 的新命令层与 supercall 结构适配。
2. `patches/0002-gcc-compat.patch`：`susfs_uname_phys.c` 显式接住 `copy_to_user` 返回值（GCC warn_unused_result）；r8 的 `__visible` 函数已不再是 static，旧可见性宏与 6.18 namespace 补丁不再需要。
3. `patches/0003-kallrecon-v1-padding.patch`：根据相邻符号数恢复 kallrecon v1 offsets 表头，避免前导 padding 被误计为符号；按 r8 的 discover.c 适配。
4. `patches/0004-fork-features.patch`：加入本项目三个默认关闭的内核特性层并接入 Makefile / susfs_main.c：
   - `bl_hide.c/.h` + `bl_hide_dt.h` + `bl_hide_rewrite.h`：`kernel_bl_hide`（cmdline / bootconfig / device-tree 的等长 BL 视图改写）
   - `spoof_prop.c/.h`：`prop_spoof`（属性区 page cache 重写）
   - `proc_view.c/.h` + `proc_view_rewrite.h`：`proc_view`（/proc/version、osrelease、version_signature 视图）
   - Makefile 增加 `KASAN_SANITIZE := n`，避免 KASAN 拦截器引入未导出的 `__asan_*` 符号。

详细差异、构建与验证见 `docs/FORK.md`、`tools/qemu/README.md` 和
`docs/qemu-133-bl/`（当前）和 `docs/qemu-133/`（历史）。测试内核不是发行内核，模块的 CRC 版本检查被清空，真机兼容性另行验收。

## 为什么把源码放进仓库

1. GPL-2.0 要求分发二进制时提供对应源码
2. fork 之后必须能对上「我们发出去的 .ko 到底由哪份源码编出来」
3. 上游 tag 被删/改名时仍有据可查

## 获取原始基线（不要覆盖当前已打补丁的工作树）

```sh
gh api repos/inforcqb/susfs4ksu-for-lkm/tarball/v2.4.0-r8 > /tmp/src.tgz
sha256sum /tmp/src.tgz   # 应与上表一致
mkdir -p /tmp/susfs-upstream-base
tar xzf /tmp/src.tgz --strip-components=1 -C /tmp/susfs-upstream-base
# 在独立目录依序应用本仓库 patches/0001、0002、0003、0004；保留当前工作树。
```
