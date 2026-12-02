#!/bin/bash
F=/root/kb/bl-final.5ha6bewf/artifacts/build-android15-6.6.ITWfmF/input
C=/mnt/d/aimod/ksu-audit/release-repo/source/upstream-lkm/kernel
diff -u "$F/bl_hide.c" "$C/bl_hide.c" | head -80
