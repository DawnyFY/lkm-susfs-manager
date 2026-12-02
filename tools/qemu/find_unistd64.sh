#!/bin/bash
cd /mnt/d/kernel-src/android16-6.12-src
echo "== who mentions unistd_64.h"
grep -rn "unistd_64.h" --include=Kbuild --include=Makefile --include="*.sh" --include="*.py" . 2>/dev/null | head -8
echo "== same in 6.6"
cd /mnt/d/kernel-src/android15-6.6-src
grep -rn "unistd_64.h" --include=Kbuild --include=Makefile . 2>/dev/null | head -5
