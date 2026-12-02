#!/bin/bash
echo "=== build dirs under /root/kb/qemu-fix/artifacts"
ls -dt /root/kb/qemu-fix/artifacts/build-* 2>/dev/null | head -10
echo "=== any frozen input trees anywhere"
find /root/kb /tmp -maxdepth 4 -type d -name input -path "*build-*" 2>/dev/null | head -10
