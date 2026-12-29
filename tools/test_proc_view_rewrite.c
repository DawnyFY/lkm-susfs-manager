/* SPDX-License-Identifier: GPL-2.0 */
/* proc_view 的 /proc/version 行改写：宿主机单测。
 * 治的就是「release 换对了、但行尾被截断」这类回归——用真实内核字符串喂进来断言。 */
#include <stdio.h>
#include <string.h>
#include "proc_view_rewrite.h"

static int failures;
static void expect(const char *name, int cond)
{
    printf("%s  %s\n", cond ? "PASS" : "FAIL", name);
    if (!cond) failures++;
}

int main(void)
{
    static const char *real =
        "Linux version 6.6.77-android15-8-gca30f3b4bef6-abogki440974771-4k "
        "(root@DESKTOP-Q55Q497) (Ubuntu clang version 18.1.3 (1ubuntu1), Ubuntu LLD 18.1.3) "
        "#6 SMP PREEMPT Sat Nov 28 22:10:34 CST 2026\n";
    static const char *classic = "#1 SMP PREEMPT Wed Jan  1 00:00:00 UTC 2025";
    char buf[768];
    int n;

    /* 1) Android GKI 真实形状：两组括号，尾部是构建时间 */
    memset(buf, 0, sizeof(buf));
    strcpy(buf, real);
    n = pv_rewrite_version_line(buf, strlen(real), sizeof(buf), "5.99.0-android99-8-gdeadbeef", classic);
    expect("形状1 release 已替换", strstr(buf, "5.99.0-android99-8-gdeadbeef") != NULL);
    expect("形状1 原 release 消失", strstr(buf, "6.6.77-android15") == NULL);
    expect("形状1 尾部 version 已替换为目标值",
           strstr(buf, "#6 SMP PREEMPT Sat Nov 28 22:10:34 CST 2026") == NULL &&
           strstr(buf, classic) != NULL);
    expect("形状1 编译器信息保留", strstr(buf, "Ubuntu clang version 18.1.3") != NULL);
    expect("形状1 返回值与内容长度一致", n == (int)strlen(buf));

    /* 2) 经典形状：release (version) machine */
    {
        static const char *cls = "Linux version 6.6.0 (#1 SMP TEST) aarch64\n";
        memset(buf, 0, sizeof(buf));
        strcpy(buf, cls);
        n = pv_rewrite_version_line(buf, strlen(cls), sizeof(buf), "5.99.0-test", classic);
        expect("形状2 release 已替换", strstr(buf, "5.99.0-test") != NULL);
        expect("形状2 版本段已替换", strstr(buf, "#1 SMP TEST") == NULL && strstr(buf, classic) != NULL);
        expect("形状2 machine 保留", strstr(buf, "aarch64") != NULL);
    }

    /* 3) 非目标行：原样放过 */
    {
        static const char *other = "something else entirely\n";
        memset(buf, 0, sizeof(buf));
        strcpy(buf, other);
        n = pv_rewrite_version_line(buf, strlen(other), sizeof(buf), "5.99.0-test", "");
        expect("非目标行不动", n == -EINVAL && strcmp(buf, other) == 0);
    }

    /* 4) 目标缓冲不够：必须 -ENOSPC，不能写半截 */
    memset(buf, 0, sizeof(buf));
    strcpy(buf, real);
    n = pv_rewrite_version_line(buf, strlen(real), 16, "5.99.0-android99-8-gdeadbeef", "");
    expect("缓冲不足返回 ENOSPC", n == -ENOSPC);

    /* 5) 只给 release、不给 version：尾部仍必须完整 */
    memset(buf, 0, sizeof(buf));
    strcpy(buf, real);
    n = pv_rewrite_version_line(buf, strlen(real), sizeof(buf), "5.99.0-only", "");
    expect("仅换 release 时尾部完整", strstr(buf, "#6 SMP PREEMPT") != NULL && strstr(buf, "5.99.0-only") != NULL);

    /* 6) release 后是换行再空格：必须折叠成单空格，不能留换行 */
    {
        static const char *split =
            "Linux version 6.6.77-android15-8-gdeadbeef-4k\n (root@host) #1 SMP PREEMPT\n";
        memset(buf, 0, sizeof(buf));
        strcpy(buf, split);
        n = pv_rewrite_version_line(buf, strlen(split), sizeof(buf), "5.99.0-x", "");
        expect("换行形态被折叠成单空格", strstr(buf, "5.99.0-x (root@host)") != NULL);
        expect("换行形态不残留换行", strstr(buf, "5.99.0-x\n") == NULL);
        expect("换行形态尾部保留", strstr(buf, "#1 SMP PREEMPT") != NULL);
    }

    /* 7) 入参自带结尾换行（sysfs 写入常见）：输出不能带换行 */
    {
        static const char *cls2 = "Linux version 6.6.0 (#1 SMP X) aarch64\n";
        memset(buf, 0, sizeof(buf));
        strcpy(buf, cls2);
        n = pv_rewrite_version_line(buf, strlen(cls2), sizeof(buf), "5.99.0-t\n", "");
        expect("入参换行被修剪", strstr(buf, "5.99.0-t\n") == NULL && strstr(buf, "5.99.0-t (") != NULL);
    }

    /* 8) 编译器信息必须保留（删掉 compilerish 判定后这条会红） */
    {
        memset(buf, 0, sizeof(buf));
        strcpy(buf, real);
        n = pv_rewrite_version_line(buf, strlen(real), sizeof(buf), "5.99.0-android99-8-gdeadbeef", classic);
        expect("编译器信息被保留（未被误替换）", strstr(buf, "root@DESKTOP-Q55Q497") != NULL);
    }

    /* 9) 超长 release（95 字符上限附近）：不能崩，且不产生半截 */
    {
        char longrel[96];
        memset(longrel, 'x', 95);
        longrel[95] = 0;
        memset(buf, 0, sizeof(buf));
        strcpy(buf, real);
        n = pv_rewrite_version_line(buf, strlen(real), sizeof(buf), longrel, "");
        expect("超长 release 不越界", n == -EINVAL || n == -ENOSPC || (n > 0 && n == (int)strlen(buf)));
        expect("超长 release 后字符串终止", memchr(buf, 0, sizeof(buf)) != NULL);
    }

    printf("\n%s\n", failures ? "HAS FAILURE" : "ALL PASS");
    return failures ? 1 : 0;
}
