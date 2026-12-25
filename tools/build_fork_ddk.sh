#!/bin/bash
# 用上游固定的 DDK 镜像构建 fork KO。
#
# 为什么必须这样做（踩过的坑）：用本仓库自建的 GKI 头树编译，产物 vermagic、
# struct module 大小、__versions 都"看起来对"，但装到真机加载瞬间静默复位
# （console=ttynull + panic 不落盘，看不到任何日志）。同一份源码在 DDK 镜像里
# 编译出来则完全正常。差别在构建环境：DDK 提供该 KMI 真实的 GKI 头、
# Module.symvers 与固定版本 clang，本仓库自建树不具备。
#
# 镜像按 digest 固定（tag 可变，digest 不可变），与上游 CI 矩阵一致。
# 优先复用本地缓存（ghcr.nju.edu.cn / ghcr.io），每个 KMI 在独立临时目录构建，
# 避免污染 source/upstream-lkm/kernel 或跨 KMI 残留 .o/.cmd。
set -eu

REPO=$(cd "$(dirname "$0")/.." && pwd)
SRC="$REPO/source/upstream-lkm"
OUT=${1:-$REPO/build/fork}
SUFFIX=${2:-20260828}

ORDER="android12-5.10 android13-5.10 android13-5.15 android14-5.15 android14-6.1 android15-6.6 android16-6.12 android17-6.18"
digest_for() {
  case "$1" in
    android12-5.10) echo 272ada1e61c525116032246df2a790d1ccec1804b7a9e0b09203c5e650dcb78e ;;
    android13-5.10) echo e5ce038ba38408ad26aae1f2622cfb44dfbf6634b025bf197aa08beac0794f5b ;;
    android13-5.15) echo 9e68cd9fcab748584755d31ba88ef134efc938dbde17f258c2652315f6cd81cd ;;
    android14-5.15) echo bbf697a8fe995704268eef710921c9d2ea4f146954690d7ea97887f3a4014a6a ;;
    android14-6.1)  echo 1dd6ac340b627a90a4031d6d0df6b129d8cc949b139fb56032c898f023d3d5d3 ;;
    android15-6.6)  echo 51159bc935c75a282fc65bc87e02f16bd098d1cdf55dc558c4fdd0fcf7a132e2 ;;
    android16-6.12) echo fd3ec5cc71d7f2716212e9df8d5674a9afe68fb769282fcac87b83f207f949ee ;;
    android17-6.18) echo fb8b66200bf402cf65a751060fc1aa29524b9fa8840feef16c7b196a4f3f0e6e ;;
    *) echo "" ;;
  esac
}

command -v docker >/dev/null || { echo "需要 docker" >&2; exit 1; }
mkdir -p "$OUT"

fail=0
for kmi in $ORDER; do
  d=$(digest_for "$kmi")
  [ -n "$d" ] || { echo "未知 KMI: $kmi" >&2; fail=1; continue; }
  echo "== $kmi"
  img=""
  for reg in ghcr.nju.edu.cn ghcr.io; do
    cand="$reg/ylarod/ddk-min:$kmi-$SUFFIX@sha256:$d"
    if docker image inspect "$cand" >/dev/null 2>&1; then
      img="$cand"
      break
    fi
  done
  if [ -z "$img" ]; then
    img="ghcr.io/ylarod/ddk-min:$kmi-$SUFFIX@sha256:$d"
    echo "  pulling $img"
    docker pull -q "$img" >/dev/null || { echo "  拉取镜像失败"; fail=1; continue; }
  fi
  work=$(mktemp -d)
  cp -a "$SRC/kernel" "$work/kernel"
  if docker run --rm --privileged -v "$work":/work -v "$OUT":/out -w /work "$img" \
    bash -c "cd /work/kernel && make -C \"\$KDIR\" M=/work/kernel ARCH=arm64 CC=clang LLVM=1 LLVM_IAS=1 modules -j\$(nproc) >/tmp/build.log 2>&1 && cp -f /work/kernel/susfs_guard_lkm.ko /out/susfs_guard_lkm-$kmi.ko && echo \"  ok \$(stat -c%s /out/susfs_guard_lkm-$kmi.ko) bytes\" || { echo \"  构建失败\"; tail -12 /tmp/build.log; exit 1; }"; then
    :
  else
    fail=1
  fi
  rm -rf "$work"
done
exit $fail
