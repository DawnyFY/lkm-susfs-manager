#!/bin/bash
set -u
SRC=/tmp/src-android16-6.12; O=/tmp/gkibuild-android16-6.12
rm -f "$O/arch/arm64/include/generated/uapi/asm/unistd_64.h"
echo "== archheaders"
make -C "$SRC" O="$O" ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- archheaders > /tmp/archhdr.log 2>&1; echo "rc=$?"; tail -4 /tmp/archhdr.log
F="$O/arch/arm64/include/generated/uapi/asm/unistd_64.h"
echo "== generated:"; [ -f "$F" ] && { wc -c "$F"; grep -c "__NR_" "$F"; } || echo missing
