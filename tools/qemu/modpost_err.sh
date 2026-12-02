#!/bin/bash
D=$(ls -dt /tmp/fork-133-build/build-5.10-android12.* 2>/dev/null | head -1)
tail -40 "$D/build.log"
echo "=== modversions in config"
grep -E "^CONFIG_MODVERSIONS" /tmp/gkibuild-5.10-android12/.config || echo "CONFIG_MODVERSIONS not set"
