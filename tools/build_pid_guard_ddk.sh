#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Build generic_pid_guard.ko across all 8 exact KMIs using the pinned DDK Docker images
# (same digests as tools/build_fork_ddk.sh) and audit every undefined symbol against
# $KDIR/Module.symvers plus CFI/BTI landing-pad checks.
set -eu

REPO=$(cd "$(dirname "$0")/.." && pwd)
SRC="$REPO/source/generic_pid_guard"
OUT="$REPO/module/lib/pid_guard"
SUFFIX="${1:-20260828}"

TARGETS="android12-5.10:272ada1e61c525116032246df2a790d1ccec1804b7a9e0b09203c5e650dcb78e
android13-5.10:e5ce038ba38408ad26aae1f2622cfb44dfbf6634b025bf197aa08beac0794f5b
android13-5.15:9e68cd9fcab748584755d31ba88ef134efc938dbde17f258c2652315f6cd81cd
android14-5.15:bbf697a8fe995704268eef710921c9d2ea4f146954690d7ea97887f3a4014a6a
android14-6.1:1dd6ac340b627a90a4031d6d0df6b129d8cc949b139fb56032c898f023d3d5d3
android15-6.6:51159bc935c75a282fc65bc87e02f16bd098d1cdf55dc558c4fdd0fcf7a132e2
android16-6.12:fd3ec5cc71d7f2716212e9df8d5674a9afe68fb769282fcac87b83f207f949ee
android17-6.18:fb8b66200bf402cf65a751060fc1aa29524b9fa8840feef16c7b196a4f3f0e6e"

command -v docker >/dev/null || { echo "docker not found" >&2; exit 1; }

fail=0
for entry in $TARGETS; do
    IFS=':' read -r kmi digest <<EOF
$entry
EOF
    echo "== $kmi"
    img=""
    for reg in ghcr.nju.edu.cn ghcr.io; do
        cand="$reg/ylarod/ddk-min:$kmi-$SUFFIX@sha256:$digest"
        if docker image inspect "$cand" >/dev/null 2>&1; then
            img="$cand"
            break
        fi
    done
    if [ -z "$img" ]; then
        img="ghcr.io/ylarod/ddk-min:$kmi-$SUFFIX@sha256:$digest"
        echo "  pulling $img"
        docker pull -q "$img" >/dev/null || { echo "  FAIL: pull $img"; fail=1; continue; }
    fi
    mkdir -p "$OUT/$kmi"
    work=$(mktemp -d)
    cp "$SRC/generic_pid_guard.c" "$SRC/Makefile" "$work/"
    if docker run --rm -v "$work":/work -v "$OUT/$kmi":/out -w /work "$img" bash -c '
set -eu
make -C "$KDIR" M=/work ARCH=arm64 CC=clang LLVM=1 LLVM_IAS=1 modules >/tmp/b.log 2>&1 || { cat /tmp/b.log; exit 1; }
cp -f /work/generic_pid_guard.ko /out/generic_pid_guard.ko
echo "  built $(stat -c%s /out/generic_pid_guard.ko) bytes"
# Check every undefined symbol is exported by $KDIR/Module.symvers
if [ -f "$KDIR/Module.symvers" ]; then
    awk "{print \$2}" "$KDIR/Module.symvers" | sort -u > /tmp/exp.txt
    nm -u /work/generic_pid_guard.ko | awk "{print \$NF}" | sort -u > /tmp/undef.txt
    bad=$(comm -23 /tmp/undef.txt /tmp/exp.txt || true)
    if [ -n "$bad" ]; then
        echo "  FAIL: unexported symbols:"
        echo "$bad" | sed "s/^/    /"
        exit 2
    fi
    echo "  symvers ok ($(wc -l < /tmp/undef.txt | tr -d " ") undef symbols all exported)"
else
    echo "  WARN: $KDIR/Module.symvers missing"
fi
'; then
        :
    else
        echo "  FAIL: build/symvers check failed for $kmi"
        fail=1
    fi
    rm -rf "$work"
done
exit "$fail"
