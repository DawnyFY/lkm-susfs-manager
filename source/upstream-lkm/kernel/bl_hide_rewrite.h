/* SPDX-License-Identifier: GPL-2.0 */
#ifndef SUSFS_BL_HIDE_REWRITE_H
#define SUSFS_BL_HIDE_REWRITE_H

/* Caller supplies size_t, memcmp/memcpy/memmove. No allocation in probe context. */
static int bl_space(char c)
{
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

static int bl_hide_rewrite(char *buf, size_t *length, size_t capacity, int lines)
{
    static const struct { const char *key, *value; size_t klen, vlen; } rules[] = {
#define BL_RULE(k, v) { k, v, sizeof(k) - 1, sizeof(v) - 1 }
        BL_RULE("androidboot.verifiedbootstate", "green"),
        BL_RULE("androidboot.flash.locked", "1"),
        BL_RULE("androidboot.vbmeta.device_state", "locked"),
        BL_RULE("androidboot.device_state", "locked"),
#undef BL_RULE
    };
    size_t n = *length, pos = 0, i;
    int changed = 0;
    if (n > capacity) return -1;
    while (pos < n) {
        size_t start, end, a, b;
        char quote = 0;
        while (pos < n && bl_space(buf[pos])) pos++;
        start = pos;
        for (; pos < n; pos++) {
            char c = buf[pos];
            if (lines && c == '\n') break;
            if (c == '\\' && pos + 1 < n) { pos++; continue; }
            if (quote) { if (c == quote) quote = 0; }
            else if (c == '"' || c == '\'') quote = c;
            else if (!lines && bl_space(c)) break;
        }
        end = pos;
        if (quote) continue;
        for (i = 0; i < sizeof(rules) / sizeof(rules[0]); i++) {
            size_t old, next;
            if (end - start < rules[i].klen ||
                memcmp(buf + start, rules[i].key, rules[i].klen)) continue;
            a = start + rules[i].klen;
            if (lines) while (a < end && bl_space(buf[a])) a++;
            if (a >= end || buf[a++] != '=') continue;
            if (lines) while (a < end && bl_space(buf[a])) a++;
            b = end;
            if (lines) while (b > a && bl_space(buf[b - 1])) b--;
            if (a < b && (buf[a] == '"' || buf[a] == '\'')) {
                if (b - a < 2 || buf[b - 1] != buf[a]) continue;
                a++; b--;
            }
            /* Only scalar values. Never rewrite arrays, escapes or embedded keys. */
            for (next = a; next < b; next++)
                if (bl_space(buf[next]) || buf[next] == '"' || buf[next] == '\'' ||
                    buf[next] == '\\' || buf[next] == ',') break;
            if (next != b) continue;
            old = b - a;
            if (rules[i].vlen > old && rules[i].vlen - old > capacity - n)
                return -1;
            next = n - old + rules[i].vlen;
            memmove(buf + a + rules[i].vlen, buf + b, n - b);
            memcpy(buf + a, rules[i].value, rules[i].vlen);
            pos = end - old + rules[i].vlen;
            n = next;
            *length = n;
            changed++;
            break;
        }
    }
    return changed;
}
#endif
