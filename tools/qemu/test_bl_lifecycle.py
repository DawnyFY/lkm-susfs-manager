#!/usr/bin/env python3
"""Compile actual BL control code with minimal host stubs, never kernel/device code."""
import pathlib
import shutil
import subprocess
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
SOURCE = HERE.parents[1]/'source/upstream-lkm/kernel/bl_hide.c'
STUB = r'''
#ifndef BL_HOST_STUB
#define BL_HOST_STUB
#include <assert.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#define IS_ENABLED(x) (x)
#define DEFINE_MUTEX(n) int n
#define mutex_lock(p) ((void)(p))
#define mutex_unlock(p) ((void)(p))
#define READ_ONCE(x) (x)
#define PAGE_SIZE 4096
#define scnprintf snprintf
#define pr_warn(...) ((void)0)
#define MODULE_PARM_DESC(...)
#define module_param_cb(name, ops, arg, mode) \
    static const void *host_##name __attribute__((used)) = ops
struct kernel_param { int unused; };
struct kernel_param_ops {
    int (*set)(const char *, const struct kernel_param *);
    int (*get)(char *, const struct kernel_param *);
};
static inline int kstrtobool(const char *s, bool *b) {
    if (!strcmp(s,"1")) { *b = true; return 0; }
    if (!strcmp(s,"0")) { *b = false; return 0; }
    return -EINVAL;
}
struct pt_regs { unsigned long regs[31]; };
struct seq_file { char *buf; size_t count, size; };
struct kretprobe_instance { unsigned char data[64]; };
struct kretprobe {
    struct { const char *symbol_name; } kp;
    int (*entry_handler)(struct kretprobe_instance *, struct pt_regs *);
    int (*handler)(struct kretprobe_instance *, struct pt_regs *);
    size_t data_size;
    int maxactive, nmissed;
};
static inline unsigned long regs_return_value(struct pt_regs *r) { return r->regs[0]; }
static inline int seq_has_overflowed(struct seq_file *m) { return m->count == m->size; }
static int calls, fail_at, live, removed;
static inline int register_kretprobe(struct kretprobe *p) {
    assert(p->kp.symbol_name && p->maxactive == 256);
    if (++calls == fail_at) return -ENOENT;
    ++live;
    return 0;
}
static inline void unregister_kretprobe(struct kretprobe *p) {
    assert(p->kp.symbol_name && live > 0);
    --live;
    ++removed;
}
#endif
'''
TEST = r'''
int main(void) {
    char status[PAGE_SIZE];
#if CONFIG_KRETPROBES
    /* Both first-probe failure and partial second-probe rollback, then retry. */
    for (int failure = 1; failure <= 2; failure++) {
        calls = live = removed = 0;
        fail_at = failure;
        assert(bl_param_set("1", NULL) == 0);
        assert(bl_requested && !bl_ready);
        int initialized = susfs_bl_hide_init() == 0;
        assert(initialized && bl_ready && !bl_requested && !bl_active && live == 0);
        assert(removed == failure - 1);
        fail_at = 0;
        assert(bl_param_set("1", NULL) == 0);
        assert(bl_requested && bl_active && live == 2);
        assert(bl_status_get(status, NULL) > 0 && strstr(status, "enabled=1"));
        if (initialized) susfs_bl_hide_exit();
        assert(!bl_ready && !bl_active && !bl_requested && live == 0);
        assert(removed == failure + 1);
    }
    /* Default-off registers nothing; repeated toggles are balanced. */
    calls = live = removed = fail_at = 0;
    assert(susfs_bl_hide_init() == 0 && calls == 0);
    for (int i = 0; i < 8; i++) {
        assert(bl_param_set("1", NULL) == 0 && live == 2);
        assert(bl_param_set("1", NULL) == 0 && live == 2);
        assert(bl_param_set("invalid", NULL) == -EINVAL && live == 2);
        assert(bl_param_set("0", NULL) == 0 && live == 0);
    }
    susfs_bl_hide_exit();
    assert(calls == 16 && removed == 16);
    puts("PASS: actual bl_hide.c initial/partial registration failure -> retry -> unload; 8 balanced cycles");
#else
    assert(bl_param_set("1", NULL) == 0);
    assert(susfs_bl_hide_init() == 0 && bl_ready && !bl_requested);
    assert(bl_param_set("1", NULL) == -EOPNOTSUPP);
    assert(bl_status_get(status, NULL) > 0 && strstr(status, "unsupported=kretprobes"));
    susfs_bl_hide_exit();
    assert(!bl_ready && !bl_active);
    puts("PASS: actual bl_hide.c CONFIG_KRETPROBES=0 strict-warning build and disabled lifecycle");
#endif
    return 0;
}
'''


class LifecycleTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which('gcc'), 'host gcc required')
    def test_actual_control_lifecycle(self):
        with tempfile.TemporaryDirectory(dir=HERE) as tmp:
            root = pathlib.Path(tmp)
            (root/'linux').mkdir()
            (root/'host.h').write_text(STUB, encoding='utf-8')
            for name in ('module', 'moduleparam', 'mutex', 'kprobes', 'seq_file', 'string'):
                (root/'linux'/f'{name}.h').write_text('#include "host.h"\n', encoding='utf-8')
            src = root/'test.c'
            src.write_text(f'#include "{SOURCE.as_posix()}"\n'+TEST, encoding='utf-8')
            for enabled in (1, 0):
                with self.subTest(kretprobes=enabled):
                    exe = root/f'test-{enabled}'
                    cmd = ['gcc', '-std=gnu11', '-Wall', '-Wextra', '-Werror', '-Wno-unused-parameter',
                           '-fsanitize=address,undefined', '-g', f'-DCONFIG_KRETPROBES={enabled}',
                           '-DCONFIG_BOOT_CONFIG=1', '-I', str(root), str(src), '-o', str(exe)]
                    result = subprocess.run(cmd, capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    result = subprocess.run([str(exe)], capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stdout+result.stderr)
                    print(result.stdout.strip())


if __name__ == '__main__':
    unittest.main()
