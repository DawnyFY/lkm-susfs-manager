/* SPDX-License-Identifier: GPL-2.0 */
/* host 单测：bl_hide 的两条改写路径。编译：cc -I<kernel dir> test_bl_hide_rewrite.c */
#include <stdio.h>
#include <string.h>
#include <stddef.h>
#include "bl_hide_rewrite.h"
#include "bl_hide_dt.h"

static int fails = 0;

static void chk(const char *name, const char *got, const char *want)
{
    if (!strcmp(got, want)) {
        printf("PASS  %s\n", name);
    } else {
        printf("FAIL  %s\n      got =[%s]\n      want=[%s]\n", name, got, want);
        fails++;
    }
}

/* seq_file 路径：/proc/bootconfig 的 "key = \"value\"" 与 /proc/cmdline 的 "key=value" */
static void run_seq(char *buf, char *out, size_t cap)
{
    size_t n = strlen(buf);
    bl_hide_rewrite(buf, &n, cap, 1);   /* lines=1: bootconfig 风格 */
    memcpy(out, buf, n); out[n] = 0;
}

static void run_cmd(char *buf, char *out, size_t cap)
{
    size_t n = strlen(buf);
    bl_hide_rewrite(buf, &n, cap, 0);   /* lines=0: 单行 cmdline 风格 */
    memcpy(out, buf, n); out[n] = 0;
}

int main(void)
{
    char a[512], out[512];

    /* --- 1) bootconfig 格式（等号带空格、值带引号）--- */
    strcpy(a, "androidboot.verifiedbootstate = \"orange\"\nandroidboot.vbmeta.device_state = \"unlocked\"\n");
    run_seq(a, out, sizeof(a));
    chk("bootconfig 带空格引号被改写", out,
        "androidboot.verifiedbootstate = \"green\"\nandroidboot.vbmeta.device_state = \"locked\"\n");

    /* --- 2) cmdline 格式 --- */
    strcpy(a, "console=ttyMSM0 androidboot.flash.locked=0 androidboot.device_state=unlocked");
    run_cmd(a, out, sizeof(a));
    chk("cmdline 等号紧邻被改写", out,
        "console=ttyMSM0 androidboot.flash.locked=1 androidboot.device_state=locked");

    /* --- 3) 已是目标值时不改动 --- */
    strcpy(a, "androidboot.verifiedbootstate = \"green\"\n");
    run_seq(a, out, sizeof(a));
    chk("已是目标值保持不变", out, "androidboot.verifiedbootstate = \"green\"\n");

    /* --- 4) 数组/多值不碰 --- */
    strcpy(a, "androidboot.vbmeta.device_state = \"unlocked,foo\"\n");
    run_seq(a, out, sizeof(a));
    chk("多值不改写", out, "androidboot.vbmeta.device_state = \"unlocked,foo\"\n");

    /* --- 5) device-tree/mrb 路径：完整窗口内改写 --- */
    strcpy(a, "androidboot.flash.locked=0 x");
    bl_dt_rewrite(a, strlen(a), sizeof(bl_dt_rules) / sizeof(bl_dt_rules[0]));
    chk("mrb 完整值可改写（1 与 0 等长）", a, "androidboot.flash.locked=1 x");

    /* --- 6) 关键回归：值被窗口截断时必须原样放弃 --- */
    /* 模拟 read(bs=4) 只拿到 "androidboot.flash.locked=unlo" 这一段 */
    strcpy(a, "androidboot.flash.locked=unlo");
    bl_dt_rewrite(a, strlen(a), sizeof(bl_dt_rules) / sizeof(bl_dt_rules[0]));
    chk("窗口截断时不改写（旧实现会左移并补空格）", a, "androidboot.flash.locked=unlo");

    printf("\n%s\n", fails ? "HAS FAILURE" : "ALL PASS");
    return fails ? 1 : 0;
}
