/* SPDX-License-Identifier: GPL-2.0 */
#ifndef SUSFS_BL_HIDE_DT_H
#define SUSFS_BL_HIDE_DT_H

/* device-tree / memory_read_from_buffer 路径的等长改写。
 * 只依赖 string.h：同一份实现既能编进内核，也能被 host 单测覆盖
 * （以前它埋在 bl_hide.c 里，没人能证明分块读会怎样）。 */

static const struct {
    const char *key;
    const char *value;
} bl_dt_rules[] = {
    { "androidboot.verifiedbootstate", "green" },
    { "androidboot.flash.locked", "1" },
    { "androidboot.vbmeta.device_state", "locked" },
    { "androidboot.device_state", "locked" },
};

static int bl_dt_is_space(char c)
{
    return c == 0x20 || c == 0x09 || c == 0x0d || c == 0x0a || c == 0;
}

/* Same-length-in, same-length-out: a shorter value shifts the tail left and the bytes freed at
 * the end become spaces, so no offset into the buffer becomes invalid.
 *
 * 关键：len 是本次 read() 返回的字节数，不是属性总长度。
 * 调用方必须先确认窗口内看到了值的终止符，否则改写会把「尚未返回的后续内容」当成
 * 值的一部分整体左移并在尾部补空格。 */
static void bl_dt_rewrite(char *buf, size_t len, size_t rules_count)
{
    size_t r, i;

    for (r = 0; r < rules_count; r++) {
        const char *key = bl_dt_rules[r].key;
        const char *val = bl_dt_rules[r].value;
        size_t klen = strlen(key), vlen = strlen(val);

        for (i = 0; i + klen + 1 < len; i++) {
            size_t start, end, oldlen, shift;

            if (i > 0 && !bl_dt_is_space(buf[i - 1]))
                continue;
            if (memcmp(buf + i, key, klen) || buf[i + klen] != 0x3d)
                continue;
            start = i + klen + 1;
            for (end = start; end < len && !bl_dt_is_space(buf[end]); end++)
                ;
            if (end <= start)
                continue;
            /* 值没有在本窗口内结束：无法安全改写，跳过这一处。 */
            if (end >= len)
                continue;
            oldlen = end - start;
            if (vlen == oldlen) {
                memcpy(buf + start, val, vlen);
            } else if (vlen < oldlen) {
                shift = oldlen - vlen;
                memcpy(buf + start, val, vlen);
                memmove(buf + start + vlen, buf + end, len - end);
                memset(buf + len - shift, 0x20, shift);
            }
            i = start;
        }
    }
}

#endif
