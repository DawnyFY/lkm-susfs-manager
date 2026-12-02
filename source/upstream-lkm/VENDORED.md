# 上游 LKM 源码（vendored）

| 项 | 值 |
|---|---|
| 上游仓库 | https://github.com/inforcqb/susfs4ksu-for-lkm |
| tag | `ver2.3.0` |
| commit | `0e9f088` |
| 获取方式 | `gh api repos/inforcqb/susfs4ksu-for-lkm/tarball/ver2.3.0` |
| tarball sha256 | `9eb8155f2666da3e9c1d239ad59894bc35fea7f4515054b04784290c366295d2` |
| 落地日期 | 2026-11-28 |
| 许可 | GPL-2.0（见同目录 LICENSE） |
| 文件数 | 217（`kernel/` 全部源码 + LICENSE + PROC_INTERFACES.md） |

## 与上游的差异

本目录以表中上游版本为基线，已应用以下本地补丁，并删除了
`kernel/kallrecon/.github/` 与两处 `.gitignore`：

1. `patches/0001-proc-add-loop.patch`：proc add_loop 路由。
2. `patches/0002-gcc-compat.patch`：GCC 可见性宏兼容。
3. `patches/0003-kallrecon-v1-padding.patch`：根据符号数恢复 v1 offsets 真正起点，避免前导 padding 误计。
4. `patches/0004-experimental-bl-proc-view.patch`：默认关闭、全局四键 BL proc 视图实验及初始化/卸载生命周期。

详细差异、构建与验证见 `docs/FORK.md`、`tools/qemu/README.md` 和
`docs/qemu-133-bl/`（当前）和 `docs/qemu-133/`（历史）。测试内核不是发行内核，模块的 CRC 版本检查被清空，真机兼容性另行验收。

## 为什么把源码放进仓库

1. GPL-2.0 要求分发二进制时提供对应源码
2. fork 之后必须能对上「我们发出去的 .ko 到底由哪份源码编出来」
3. 上游 tag 被删/改名时仍有据可查

## 获取原始基线（不要覆盖当前已打补丁的工作树）

```sh
gh api repos/inforcqb/susfs4ksu-for-lkm/tarball/ver2.3.0 > /tmp/src.tgz
sha256sum /tmp/src.tgz   # 应与上表一致
mkdir -p /tmp/susfs-upstream-base
tar xzf /tmp/src.tgz --strip-components=1 -C /tmp/susfs-upstream-base
# 在独立目录依序应用本仓库 patches/0001、0002、0003、0004；保留当前工作树。
```
