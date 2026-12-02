#!/bin/bash
set -u
SRC=/tmp/src-android16-6.12; O=/tmp/gkibuild-android16-6.12
KMI=${1:-android16-6.12}
MAKE="make -C $SRC O=$O ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu-"
rm -f "$O/arch/arm64/include/generated/uapi/asm/unistd_64.h"
$MAKE archprepare > /tmp/gkibuild-$KMI.archprep.log 2>&1; echo "archprepare rc=$?"
F="$O/arch/arm64/include/generated/uapi/asm/unistd_64.h"
echo "unistd_64.h: $([ -f "$F" ] && echo "$(wc -c < $F) bytes / $(grep -c __NR_ $F) syscalls" || echo missing)"
$MAKE prepare > /tmp/gkibuild-$KMI.prep.log 2>&1; echo "prepare rc=$?"; grep -m2 "error:" /tmp/gkibuild-$KMI.prep.log || true
$MAKE modules_prepare > /tmp/gkibuild-$KMI.mprep.log 2>&1; echo "modules_prepare rc=$?"; tail -2 /tmp/gkibuild-$KMI.mprep.log
