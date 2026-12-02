#!/usr/bin/env python3
"""Fail closed: process success alone is not a kernel test result."""
import pathlib
import re
import sys

REQUIRED = set("mounts loader module node fixtures initial_absent add_loop pending "
               "create_target resolved root_visible app_uid app_control app_enoent "
               "app_dirent_hidden app_child".split())


def validate(text, exit_code):
    if exit_code != 0:
        return f"QEMU exit={exit_code} (timeout/crash/launcher error)"
    if re.search(r"Kernel panic|Oops:|BUG:|Unable to handle kernel|KASAN:|BPF:.*(?:Invalid|invalid)", text):
        return "kernel diagnostic failure"
    if re.search(r"^QEMU_TEST (?:FAIL|RESULT=FAIL)", text, re.M):
        return "guest assertion failed"
    seen = set(re.findall(r"^QEMU_TEST PASS ([a-z_]+)$", text, re.M))
    if missing := REQUIRED - seen:
        return "missing assertions: " + ", ".join(sorted(missing))
    if len(re.findall(r"^QEMU_TEST RESULT=PASS$", text, re.M)) != 1:
        return "expected exactly one final PASS"
    return None


if __name__ == "__main__":
    error = validate(pathlib.Path(sys.argv[1]).read_text(errors="replace"), int(sys.argv[2]))
    print("FAIL: " + error if error else "PASS: all 16 guest assertions and kernel diagnostics")
    sys.exit(bool(error))
