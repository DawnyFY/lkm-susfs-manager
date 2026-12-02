#!/usr/bin/env python3
"""Compile the actual v1 recovery/verification functions with bounded memory stubs."""
import os
import pathlib
import subprocess
import tempfile

SOURCE = pathlib.Path(__file__).resolve().parents[2] / 'source/upstream-lkm/kernel/kallrecon/lib/discover.c'
source = SOURCE.read_text()
verify = source[source.index('static int verify_offsets_rb('):source.index('/* v3 (7.0+')]
recover = source[source.index('static void publish_offsets('):source.index('/* verify a candidate offsets run')]
preamble = r'''
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
typedef uint32_t u32;
#define KS_RUN_MIN 5000
#define KS_RB_SEARCH 4096
#define KS_PAGE_MASK 0xFFFUL
#define KS_MODE_RB 0
#define ks_dbg(...) ((void)0)
static _Alignas(8) unsigned char memory[65536];
static unsigned long kloffs_addr, kltable_addr, klbase_addr, klbase_val;
static unsigned int klnum_val;
static int kl_addr_mode;
static const unsigned long expected_rb = 0xffffffc008000000UL;
static int safe_read(void *dst, const void *src, size_t size) {
    uintptr_t p = (uintptr_t)src, lo = (uintptr_t)memory;
    if (p < lo || p > lo + sizeof(memory) - size) return -1;
    memcpy(dst, src, size); return 0;
}
static int ks_addr_try(unsigned long rb, u32 off, int *mode) {
    *mode = KS_MODE_RB;
    return rb == expected_rb && off >= 0x10000 && off < 0x200000;
}
'''
main = r'''
static void test(unsigned int n, int padding, int real_zeros, int len_delta, int corrupt) {
    memset(memory, 0, sizeof(memory));
    unsigned long cand = (unsigned long)memory + 64;
    unsigned long head = cand + padding * 4;
    u32 *offsets = (u32 *)head;
    for (unsigned int i = real_zeros; i < n; i++) offsets[i] = 0x10000 + i * 4;
    unsigned long base = (head + n * 4 + 7) & ~7UL;
    memcpy((void *)base, &expected_rb, 8);
    memcpy((void *)(base + 8), &n, 4);
    kltable_addr = base + 1024;
    if (corrupt == 1) *(u32 *)cand = 99;
    if (corrupt == 2) *(u32 *)(base + 8) = n + 100;
    if (corrupt == 3) *(unsigned long *)base = 0;
    unsigned long best = 0; int count = 0;
    int ok = commit_offsets_v1(cand, n + padding + len_delta, &best, &count);
    assert(ok == !corrupt);
    if (ok) {
        assert(best == head && count == (int)n);
        assert(kloffs_addr == head && klnum_val == n);
        assert(klbase_addr == base && klbase_val == expected_rb);
    }
}
int main(void) {
    int cases = 0;
    for (int n = 5001; n <= 5002; n++)
        for (int p = 0; p <= 8; p += 2)
            for (int z = 1; z <= 3; z++)
                for (int delta = -1; delta <= 1; delta++) {
                    test(n, p, z, delta, 0); cases++;
                }
    test(5001, 1000, 2, 0, 0); cases++;
    for (int bad = 1; bad <= 3; bad++) { test(5001, 6, 2, 0, bad); cases++; }
    printf("PASS: %d v1 padding/count/zero-alias/corruption cases\n", cases);
}
'''
with tempfile.TemporaryDirectory(prefix='susfs-v1-test-') as temp:
    temp = pathlib.Path(temp)
    c = temp / 'test.c'
    c.write_text(preamble + verify + recover + main)
    exe = temp / 'test'
    subprocess.run([os.environ.get('HOST_CC', 'cc'), '-std=gnu11', '-Wall', '-Wextra', '-Werror',
                    '-fsanitize=address,undefined', '-g', str(c), '-o', str(exe)], check=True)
    subprocess.run([str(exe)], check=True)
