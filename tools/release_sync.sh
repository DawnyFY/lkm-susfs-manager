#!/bin/sh
# 一条命令完成「重建 WebUI → 出包 → 钉 manifest → 门禁」，不发布。
#
# 背景（详见 HANDOFF.md「出包顺序」）：
#   1) node 只在 Windows 侧，WSL 里 build_webui.sh 会报「需要 node」并悄悄留旧产物；
#   2) provenance.json 在 zip 内，改它的哈希会改变 manifest，而 manifest 又写回
#      tools/release_manifest.sha256 —— 自指，跑一遍到不了不动点，要连跑到 manifest 稳定；
#   3) 门禁必须按「当前 zip」跑，不能 dist/*.zip：本地残留的旧包会让 license 检查报无关 GAP。
#
# 用法：
#   sh tools/release_sync.sh                # 需要 node（Windows 侧）：重建 webroot 再出包
#   sh tools/release_sync.sh --skip-webui   # 已有新 webroot（WSL 可用）：只出包 + 门禁
#   sh tools/release_sync.sh --help
#
# 明确不做：不改版本号、不打 tag、不发 Release、不动 update.json。
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 1
cd "$ROOT" || exit 1

SKIP_WEBUI=0
for arg in "$@"; do
    case "$arg" in
        --skip-webui) SKIP_WEBUI=1 ;;
        -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $arg（--help 看用法）" >&2; exit 2 ;;
    esac
done

# 解释器探测：Windows 上 python3 可能只是应用商店的占位 stub，必须真跑一次才算数
PY=""
for cand in python3 python; do
    if command -v "$cand" >/dev/null 2>&1 && "$cand" -c "import sys; raise SystemExit(0 if sys.version_info[0] == 3 else 1)" >/dev/null 2>&1; then
        PY=$cand; break
    fi
done
[ -n "$PY" ] || { echo "找不到可用的 python3" >&2; exit 1; }

fail() { echo "" >&2; echo "FAILED: $*" >&2; exit 1; }

# ---- 1) WebUI ----
if [ "$SKIP_WEBUI" = "1" ]; then
    echo "== 跳过 WebUI 重建（--skip-webui）：假定 module/webroot 已是最新"
else
    command -v node >/dev/null 2>&1 || fail "当前环境没有 node。node 只在 Windows 侧：
    请先在 Windows 的 git-bash 里跑 sh tools/release_sync.sh，
    或先在 Windows 侧跑 bash tools/build_webui.sh，再用 --skip-webui 继续。"
    echo "== 重建 WebUI"
    bash tools/build_webui.sh >/dev/null 2>&1 || fail "build_webui.sh 失败（单独跑它看输出）"
    echo "   webroot 已重建"
fi

# ---- 2) 出包 + 钉 manifest，跑到 manifest 不再变化 ----
read_manifest() {
    "$PY" - "$1" <<'PYEOF'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    meta = z.read(".cache.meta").decode("utf-8", "replace")
for line in meta.splitlines():
    if line.startswith("manifest_sha256="):
        print(line.split("=", 1)[1].strip())
        break
PYEOF
}

# zip 字节是平台相关的（create_system / 压缩实现不同，实测 Windows 侧比 WSL 大约 37KB），
# 而三元组里的 size/sha256 记的是「本平台产物」。manifest 是内容派生的，跨平台一致。
# 所以规范做法是：webroot 在 Windows 建，出包在 WSL 跑（--skip-webui）。
case "$(uname -s 2>/dev/null)" in
    MINGW*|MSYS*|CYGWIN*)
        echo "注意：当前在 Windows 侧出包。三元组的 size/sha256 将记为 Windows 产物，"
        echo "      与 CI/WSL 的字节不同（manifest 不受影响）。规范做法见 HANDOFF「出包顺序」。" ;;
esac

VER=$("$PY" -c "import re,pathlib;print(re.search(r'^version=(\\S+)', pathlib.Path('module/module.prop').read_text(encoding='utf-8'), re.M).group(1))") \
    || fail "读不到 module/module.prop 里的 version"
ZIP="dist/susfs_allinone-$VER.zip"
echo "== 版本 $VER（不改版本号，只重出同版本产物）"

# 以前的值作为初值：内容没变时第一轮就判定收敛，省掉一次打包
prev=$(cat tools/release_manifest.sha256 2>/dev/null | tr -d '[:space:]')
i=0
while [ "$i" -lt 3 ]; do
    i=$((i + 1))
    echo "-- 第 $i 轮：出包"
    rm -f "$ZIP"
    "$PY" tools/build_module_zip.py >/dev/null 2>&1 || fail "build_module_zip.py 失败"
    [ -f "$ZIP" ] || fail "没有生成 $ZIP"

    NOW=$(read_manifest "$ZIP") || fail "读不到 .cache.meta 里的 manifest_sha256"
    printf '%s\n' "$NOW" > tools/release_manifest.sha256
    "$PY" tools/update_artifact_triple.py >/dev/null 2>&1 || fail "update_artifact_triple.py 失败"

    if [ "$NOW" = "$prev" ]; then
        echo "   收敛：manifest $NOW"
        CONVERGED=1
        break
    fi
    echo "   manifest $NOW（三元组已更新，需再跑一轮确认稳定）"
    prev=$NOW
done
# 旧写法把 prev=$NOW 放在判断之后，循环耗尽时两者天然相等，永远报不了「没收敛」。
[ "${CONVERGED:-0}" = "1" ] || fail "3 轮内没收敛，manifest 仍在变化：检查是否有文件在构建期间被改写"

# ---- 3) 门禁（按当前 zip）----
echo "== 门禁"
GATE_LOG="/tmp/.release_sync_gate.$$.log"
gate() {
    name=$1; shift
    if "$@" >"$GATE_LOG" 2>&1; then
        echo "   OK   $name"
    else
        echo "   FAIL $name"
        # 首行通常是最有信息量的那句，别被后面的堆栈挤出窗口
        head -6 "$GATE_LOG" | sed 's/^/        /'
        GATE_RC=1
    fi
}
GATE_RC=0
gate check_zip            "$PY" tools/check_zip.py "$ZIP"
# 本地这道门禁是「刚写进去的值拿来校验刚出的包」，恒成立、无信息量；
# 它的真正价值在 CI（拿仓库里提交的门禁值比 CI 重建的包）。这里只用来兜住文件损坏。
gate check_release_manifest "$PY" tools/check_release_manifest.py "$ZIP"
gate check_release_notes  "$PY" tools/check_release_notes.py
gate check_no_crlf        "$PY" tools/check_no_crlf.py
gate check_multiline_literals "$PY" tools/check_multiline_literals.py
gate check_update_json    "$PY" tools/check_update_json.py
gate check_license_compliance "$PY" tools/check_license_compliance.py "$ZIP"
# 产物特性门禁：8 套 fork KO 必须真的含各层（检查的是包内字节，不是文件名）
gate check_fork_features "$PY" tools/check_fork_features.py "$ZIP"
# 布局门禁：包内 fork KO 的 this_module 段大小与 init/exit 偏移必须与参考表一致。
# 校验对象是 ZIP 内容（不是工作树），避免「工作树对、包里的字节不对」这种漏检。
# 通过只代表这两个字段对齐，不代表 CFI 类型哈希、符号 CRC 或结构外接口兼容。
gate check_module_layout "$PY" tools/check_module_layout.py --zip "$ZIP"
# CFI 门禁：内核开了 kCFI/CFI 时，模块里的间接调用必须带类型哈希，否则内核在调用点
# 校验失败触发 trap（console=ttynull 下表现为静默复位）。6.1+ 查 kCFI 检查序列，5.10/5.15 查 LLVM CFI。
gate check_cfi_sites "$PY" tools/check_cfi_sites.py --zip "$ZIP"
rm -f "$GATE_LOG"
[ "$GATE_RC" = "0" ] || fail "门禁未通过（见上）"

echo ""
echo "完成：$ZIP"
"$PY" - "$ZIP" <<'PYEOF'
import sys, zipfile, hashlib, pathlib
z = pathlib.Path(sys.argv[1])
data = z.read_bytes()
with zipfile.ZipFile(z) as f:
    meta = f.read(".cache.meta").decode("utf-8", "replace")
    files = len([n for n in f.namelist() if not n.endswith("/") and not n.startswith(".cache")])
man = next(l.split("=", 1)[1] for l in meta.splitlines() if l.startswith("manifest_sha256="))
print(f"  size     {len(data)}")
print(f"  sha256   {hashlib.sha256(data).hexdigest()}")
print(f"  manifest {man}")
print(f"  files    {files}")
PYEOF
echo "  未发布：没打 tag、没发 Release、update.json 未动"
