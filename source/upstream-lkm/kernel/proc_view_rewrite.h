/* SPDX-License-Identifier: GPL-2.0 */
/* /proc/version 行改写：纯函数，内核与宿主机单测共用同一份实现。
 *
 * 真实内核里形状不统一：
 *   Linux version <rel> (<compiler>) <build-version>    ← Android GKI，两组括号
 *   Linux version <rel> (<version>) <machine>           ← 经典 utsname 形状
 * 因此只替换 release 段，尾部一律原样保留；version 段仅在能确定、且不像编译器信息时替换。
 *
 * 实现用**原地 splice**（memmove 后段再写入新内容），不申请大缓冲——
 * 内核栈上限 2048 字节，最初版本用 2×768 缓冲直接把 pv_version_return 撑爆了。
 *
 * 返回：>=0 新长度；-EINVAL 形状不符（原样不动）；-ENOSPC 目标缓冲不够（调用方让 seq 扩容重来）。
 */
#ifndef SUSFS_PROC_VIEW_REWRITE_H
#define SUSFS_PROC_VIEW_REWRITE_H

#ifdef __KERNEL__
#include <linux/errno.h>
#include <linux/string.h>
#include <linux/types.h>
#else
#include <errno.h>
#include <string.h>
#include <stdbool.h>
#include <stddef.h>
#endif

#define PV_RW_ARG 96    /* 单个参数串的上限（release/version 都远小于此） */

/* 有界查找，内核/用户态行为一致 */
static inline const char *pv_rw_find(const char *s, size_t n, char c)
{
    size_t i;
    for (i = 0; i < n; i++)
        if (s[i] == c) return s + i;
    return NULL;
}

/* 去掉结尾的换行/空白：module_param_string 写入时未必剥掉，带进来就是个特征 */
static inline size_t pv_rw_trim(const char *src, char *dst, size_t cap, int strip_space)
{
    size_t n = 0;
    if (!src) { dst[0] = 0; return 0; }
    while (src[n] && n + 1 < cap) { dst[n] = src[n]; n++; }
    dst[n] = 0;
    while (n && (dst[n - 1] == '\n' || dst[n - 1] == '\r' || (strip_space && dst[n - 1] == ' ')))
        dst[--n] = 0;
    return n;
}

static inline int pv_rewrite_version_line(char *buf, size_t len, size_t cap,
                                          const char *rel, const char *ver)
{
    static const char prefix[] = "Linux version ";
    char rel_buf[PV_RW_ARG], ver_buf[PV_RW_ARG];
    const char *rel_start, *rel_end;
    size_t head_len, tail_len, rlen, vlen, n, inner, k;

    if (len < sizeof(prefix) || memcmp(buf, prefix, sizeof(prefix) - 1))
        return -EINVAL;
    rlen = pv_rw_trim(rel, rel_buf, sizeof(rel_buf), 1);
    vlen = pv_rw_trim(ver, ver_buf, sizeof(ver_buf), 0);
    if (!rlen)
        return 0;

    head_len = sizeof(prefix) - 1;
    rel_start = buf + head_len;
    rel_end = rel_start;
    while ((size_t)(rel_end - buf) < len && *rel_end && *rel_end != ' ' && *rel_end != '\n')
        rel_end++;
    if (rel_end == rel_start)
        return -EINVAL;
    /* release 后若紧跟 "\n "（banner 分段拼接），折叠成单空格 */
    if ((size_t)(rel_end - buf) + 1 < len && rel_end[0] == '\n' && rel_end[1] == ' ')
        rel_end++;

    tail_len = len - (size_t)(rel_end - buf);
    n = head_len + rlen + tail_len;
    if (n + 1 > cap)
        return -ENOSPC;
    /* 原地 splice：先把尾部搬到新位置，再写 release */
    if (rel_end != rel_start) {
        if (rlen > (size_t)(rel_end - rel_start))
            memmove(buf + head_len + rlen, rel_end, tail_len);
        else
            memmove(buf + head_len + rlen, rel_end, tail_len);
    }
    memcpy(buf + head_len, rel_buf, rlen);
    buf[n] = 0;

    /* 可选：替换版本段
     * - 真实 Linux/Android banner: Linux version <rel> (<by>@<host>) (<compiler...>) <uts.version>\n
     *   保留所有括号组（构建者/编译器信息），替换最后一个 ')' 后的 <uts.version> 段；
     * - 经典形状: Linux version <rel> (<version>) <machine>\n
     *   仅在单组括号且不像编译器信息时替换括号内内容。 */
    if (vlen) {
        const char *scan = buf + head_len + rlen;
        size_t slen = n - head_len - rlen;
        const char *op = pv_rw_find(scan, slen, '(');
        const char *first_cp = op ? pv_rw_find(op + 1, n - (size_t)(op + 1 - buf), ')') : NULL;
        if (op && first_cp) {
            const char *last_cp = first_cp;
            const char *p;
            int compilerish = 0;

            inner = (size_t)(first_cp - op) - 1;
            for (k = 0; k + 1 < inner; k++) {
                if (!strncmp(op + 1 + k, "clang", 5) || !strncmp(op + 1 + k, "gcc", 3) ||
                    op[1 + k] == '@') { compilerish = 1; break; }
            }
            for (p = first_cp + 1; (size_t)(p - buf) < n; p++) {
                if (*p == ')')
                    last_cp = p;
            }
            if (compilerish || last_cp != first_cp) {
                const char *ver_start = last_cp + 1;
                const char *ver_end;

                while ((size_t)(ver_start - buf) < n && *ver_start == ' ')
                    ver_start++;
                ver_end = ver_start;
                while ((size_t)(ver_end - buf) < n && *ver_end && *ver_end != '\n')
                    ver_end++;
                if ((size_t)(ver_start - buf) < n &&
                    (ver_end > ver_start || ver_start > last_cp + 1)) {
                    size_t a = (size_t)(ver_start - buf);
                    size_t b = (size_t)(ver_end - buf);
                    size_t nn = a + vlen + (n - b);
                    if (nn + 1 > cap)
                        return -ENOSPC;
                    memmove(buf + a + vlen, buf + b, n - b);
                    memcpy(buf + a, ver_buf, vlen);
                    n = nn;
                    buf[n] = 0;
                }
            } else {
                size_t a = (size_t)(op - buf);
                size_t b = (size_t)(first_cp + 1 - buf);
                size_t nn = a + 1 + vlen + 1 + (n - b);
                if (nn + 1 > cap)
                    return -ENOSPC;
                memmove(buf + a + 1 + vlen + 1, buf + b, n - b);
                memcpy(buf + a + 1, ver_buf, vlen);
                buf[a + 1 + vlen] = ')';
                n = nn;
                buf[n] = 0;
            }
        }
    }
    return (int)n;
}
#endif /* SUSFS_PROC_VIEW_REWRITE_H */
