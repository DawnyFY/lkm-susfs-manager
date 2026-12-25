// SPDX-License-Identifier: GPL-2.0
/*
 * proc_view：让 /proc/version、/proc/sys/kernel/osrelease、/proc/version_signature
 * 的文件视图与 SUSFS 的 uname 伪装一致。
 *
 * 背景：SUSFS 的 spoof_uname 是 kretprobe __arm64_sys_newuname 之后 copy_to_user 改写返回缓冲，
 * 全局 utsname 一个字节都没动。于是 uname(2) 是假值，而读 /proc/version 的检测器看到真值——
 * 这种"两套读数不一致"本身就是特征。
 *
 * 这里只改**读侧输出缓冲**：不碰全局 utsname，因此不改变任何内核语义（调度/ABI/模块校验都不受影响），
 * 也不会和本模块"用 /proc/version 取真实内核"的逻辑打架（调用方必须在开启前先记下真实值）。
 *
 * 三个视图各自一个 kretprobe，互相独立：某个符号在本内核不存在，就只少那一个视图。
 */
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/mutex.h>
#include <linux/kprobes.h>
#include <linux/seq_file.h>
#include <linux/string.h>
#include <linux/sysctl.h>
#include "proc_view.h"
#include "proc_view_rewrite.h"

#define PV_MAX 256

static DEFINE_MUTEX(pv_lock);
static bool pv_requested, pv_active, pv_ready;
static char pv_rel[PV_MAX] = "";     /* 伪装 release */
static char pv_ver[PV_MAX] = "";     /* 伪装 version */
static bool pv_version_ok, pv_osrel_ok, pv_vsig_ok;
/* 诊断用：最近一次 /proc/version 改写看到的长度 */

static void pv_trim_inplace(char *s)
{
    size_t len, start = 0;

    len = strlen(s);
    while (start < len && (s[start] == ' ' || s[start] == '\t' || s[start] == '\r' || s[start] == '\n'))
        start++;
    if (start)
        memmove(s, s + start, len - start + 1);
    len = strlen(s);
    while (len > 0 && (s[len - 1] == ' ' || s[len - 1] == '\t' || s[len - 1] == '\r' || s[len - 1] == '\n'))
        s[--len] = '\0';
}

static int pv_str_set(char *dst, const char *val)
{
    size_t len;
    const char *p = val ? val : "";

    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n')
        p++;
    len = strlen(p);
    while (len > 0 && (p[len - 1] == ' ' || p[len - 1] == '\t' || p[len - 1] == '\r' || p[len - 1] == '\n'))
        len--;
    if (len >= PV_MAX)
        return -ENOSPC;
    mutex_lock(&pv_lock);
    if (len)
        memcpy(dst, p, len);
    dst[len] = '\0';
    mutex_unlock(&pv_lock);
    return 0;
}

static int pv_str_get(char *buf, const char *src)
{
    int n;

    mutex_lock(&pv_lock);
    n = scnprintf(buf, PAGE_SIZE, "%s\n", src);
    mutex_unlock(&pv_lock);
    return n;
}

static int pv_rel_set(const char *val, const struct kernel_param *kp)
{
    return pv_str_set(pv_rel, val);
}

static int pv_rel_get(char *buf, const struct kernel_param *kp)
{
    return pv_str_get(buf, pv_rel);
}

static int pv_ver_set(const char *val, const struct kernel_param *kp)
{
    return pv_str_set(pv_ver, val);
}

static int pv_ver_get(char *buf, const struct kernel_param *kp)
{
    return pv_str_get(buf, pv_ver);
}

#if IS_ENABLED(CONFIG_KRETPROBES)

struct pv_seq_ctx { struct seq_file *seq; size_t start; };

static int pv_seq_entry(struct kretprobe_instance *ri, struct pt_regs *regs)
{
    struct pv_seq_ctx *c = (void *)ri->data;
    c->seq = (struct seq_file *)regs->regs[0];   /* show(m, v) on AArch64 */
    if (!c->seq) return 1;
    c->start = c->seq->count;
    return 0;
}

/* 看起来像内核 release 的 token：含 '-' 且含数字，例如 6.6.66-android15-8-g... */
static bool pv_looks_like_release(const char *s, size_t n)
{
    bool dash = false, digit = false;
    size_t i;
    for (i = 0; i < n; i++) {
        if (s[i] == '-') dash = true;
        else if (s[i] >= '0' && s[i] <= '9') digit = true;
    }
    return dash && digit && n >= 5;
}

/* 行改写实现在 proc_view_rewrite.h：纯函数、与宿主机单测共用同一份（tools/test_proc_view_rewrite.c）。 */

static int pv_version_return(struct kretprobe_instance *ri, struct pt_regs *regs)
{
    struct pv_seq_ctx *c = (void *)ri->data;
    struct seq_file *m = c->seq;
    int n;

    if (regs_return_value(regs) || !m || seq_has_overflowed(m) || m->count <= c->start)
        return 0;
    n = pv_rewrite_version_line(m->buf + c->start, m->count - c->start, m->size - c->start,
                                pv_rel, pv_ver);
    if (n > 0)
        m->count = c->start + (size_t)n;
    else if (n == -ENOSPC)
        m->count = m->size;     /* 让 seq_read 扩容重建，绝不返回半截 */
    return 0;
}

static const struct kretprobe pv_version_tmpl = {
    .kp.symbol_name = "version_proc_show",
    .entry_handler = pv_seq_entry,
    .handler = pv_version_return,
    .data_size = sizeof(struct pv_seq_ctx),
    .maxactive = 64,
};
static struct kretprobe pv_version_probe;

/* /proc/sys/kernel/osrelease：sysctl 读路径。
 * 入口参数：x0=table x1=write x2=buffer x3=lenp x4=ppos。
 * 只处理「读 osrelease」这一种；写路径与别的键一律放过。 */
struct pv_uts_ctx {
    struct ctl_table *table;
    int write;
    void *buffer;
    size_t *lenp;
    size_t cap;      /* 入口处的 *lenp 才是缓冲容量；返回时它已被内核改成输出长度 */
};

static int pv_uts_entry(struct kretprobe_instance *ri, struct pt_regs *regs)
{
    struct pv_uts_ctx *c = (void *)ri->data;
    c->table  = (struct ctl_table *)regs->regs[0];
    c->write  = (int)regs->regs[1];
    c->buffer = (void *)regs->regs[2];
    c->lenp   = (size_t *)regs->regs[3];
    c->cap    = (c->lenp && !c->write) ? *c->lenp : 0;
    return 0;
}

static int pv_uts_return(struct kretprobe_instance *ri, struct pt_regs *regs)
{
    struct pv_uts_ctx *c = (void *)ri->data;
    char rel[PV_MAX];
    size_t n;

    /* On the EOF follow-up read (*ppos > 0), proc_do_uts_string sets *lenp = 0
     * and returns 0. Never refill the buffer when *lenp == 0 or readers loop forever. */
    if (c->write || regs_return_value(regs) || !c->buffer || !c->lenp || *c->lenp == 0)
        return 0;
    if (!c->table || !c->table->procname || strcmp(c->table->procname, "osrelease"))
        return 0;
    strscpy(rel, pv_rel, sizeof(rel));
    pv_trim_inplace(rel);
    if (!rel[0]) return 0;
    /* 形状必须与真内核一致："<release>\n"，长度不含 NUL ——
     * 带 NUL 或不带换行本身就是可识别的特征。 */
    n = strlen(rel);
    if (n + 2 > c->cap)   /* 用入口处的容量判断，不能用返回时的 *lenp（那已是输出长度） */
        return 0;
    memcpy(c->buffer, rel, n);
    ((char *)c->buffer)[n] = '\n';
    *c->lenp = n + 1;
    return 0;
}

static const struct kretprobe pv_uts_tmpl = {
    .kp.symbol_name = "proc_do_uts_string",
    .entry_handler = pv_uts_entry,
    .handler = pv_uts_return,
    .data_size = sizeof(struct pv_uts_ctx),
    .maxactive = 64,
};
static struct kretprobe pv_uts_probe;

/* /proc/version_signature：Android 上通常不存在（Ubuntu 专有）。
 * 存在时的形状是 "<vendor> <release> <generation>"，只替换看起来像 release 的那一段。 */
/* /proc/version_signature 形状是 "<vendor> <release> <generation>"。
 * 只替换看起来像 release 的那个 token。
 * 注意：不能"边读边写同一块缓冲" —— 伪装值比原 token 长时，写入会盖掉后面还没读到的字节
 * （审计 M1 的实测推演）。这里改成先读进快照，再从快照拼到输出缓冲。 */
static int pv_vsig_return(struct kretprobe_instance *ri, struct pt_regs *regs)
{
    struct pv_seq_ctx *c = (void *)ri->data;
    struct seq_file *m = c->seq;
    char src[PV_MAX * 2];
    char dst[PV_MAX * 2];
    char rel[PV_MAX];
    size_t len, rlen, p = 0, out = 0;
    bool replaced = false;

    if (regs_return_value(regs) || !m || seq_has_overflowed(m) || m->count <= c->start)
        return 0;
    strscpy(rel, pv_rel, sizeof(rel));
    pv_trim_inplace(rel);
    rlen = strlen(rel);
    if (!rlen) return 0;
    len = m->count - c->start;
    if (len >= sizeof(src) || len + rlen + 2 >= sizeof(dst))
        return 0;
    memcpy(src, m->buf + c->start, len);
    src[len] = 0;

    while (p < len && out + 1 < sizeof(dst)) {
        size_t tok_start, tok_len;
        while (p < len && (src[p] == ' ' || src[p] == '\n') && out + 1 < sizeof(dst))
            dst[out++] = src[p++];
        tok_start = p;
        while (p < len && src[p] != ' ' && src[p] != '\n') p++;
        tok_len = p - tok_start;
        if (tok_len && !replaced && pv_looks_like_release(src + tok_start, tok_len) &&
            out + rlen + 1 < sizeof(dst)) {
            memcpy(dst + out, rel, rlen);
            out += rlen;
            replaced = true;
        } else if (tok_len && out + tok_len + 1 < sizeof(dst)) {
            memcpy(dst + out, src + tok_start, tok_len);
            out += tok_len;
        }
    }
    if (!replaced || out + 1 > m->size - c->start)
        return 0;
    dst[out] = 0;
    memcpy(m->buf + c->start, dst, out + 1);
    m->count = c->start + out;
    return 0;
}

static const struct kretprobe pv_vsig_tmpl = {
    .kp.symbol_name = "version_signature_proc_show",
    .entry_handler = pv_seq_entry,
    .handler = pv_vsig_return,
    .data_size = sizeof(struct pv_seq_ctx),
    .maxactive = 32,
};
static struct kretprobe pv_vsig_probe;
#endif /* CONFIG_KRETPROBES */

static int pv_set_locked(bool enable)
{
#if IS_ENABLED(CONFIG_KRETPROBES)
    int rc;
    if (enable == pv_active) { pv_requested = enable; return 0; }
    if (enable) {
        if (!pv_rel[0] && !pv_ver[0])
            return -EINVAL;         /* 没给目标值：开了也没东西可写 */
        /* 三个视图各自独立：某个符号在本内核不存在，只少那一个视图，不能整层放弃。 */
        pv_version_probe = pv_version_tmpl;
        pv_version_ok = (register_kretprobe(&pv_version_probe) == 0);
        if (!pv_version_ok)
            pr_info("susfs_guard_lkm: proc_view: /proc/version hook unavailable\n");
        pv_uts_probe = pv_uts_tmpl;
        pv_osrel_ok = (register_kretprobe(&pv_uts_probe) == 0);
        if (!pv_osrel_ok)
            pr_info("susfs_guard_lkm: proc_view: osrelease hook unavailable\n");
        pv_vsig_probe = pv_vsig_tmpl;
        pv_vsig_ok = (register_kretprobe(&pv_vsig_probe) == 0);
        if (!pv_version_ok && !pv_osrel_ok && !pv_vsig_ok) {
            rc = -ENOENT;
            return rc;
        }
    } else {
        if (pv_vsig_ok) { unregister_kretprobe(&pv_vsig_probe); pv_vsig_ok = false; }
        if (pv_osrel_ok) { unregister_kretprobe(&pv_uts_probe); pv_osrel_ok = false; }
        if (pv_version_ok) { unregister_kretprobe(&pv_version_probe); pv_version_ok = false; }
    }
    pv_active = enable;
    pv_requested = enable;
    return 0;
#else
    return enable ? -EOPNOTSUPP : 0;
#endif
}

static int pv_param_set(const char *val, const struct kernel_param *kp)
{
    bool enable;
    int rc = kstrtobool(val, &enable);
    if (rc) return rc;
    mutex_lock(&pv_lock);
    if (!pv_ready) pv_requested = enable;
    else rc = pv_set_locked(enable);
    mutex_unlock(&pv_lock);
    return rc;
}

static int pv_param_get(char *buf, const struct kernel_param *kp)
{
    int n;
    mutex_lock(&pv_lock);
    n = scnprintf(buf, PAGE_SIZE, "%d\n", pv_requested);
    mutex_unlock(&pv_lock);
    return n;
}

static int pv_status_get(char *buf, const struct kernel_param *kp)
{
    int n;
    char rel[PV_MAX];
    mutex_lock(&pv_lock);
    strscpy(rel, pv_rel, sizeof(rel));
    pv_trim_inplace(rel);
#if IS_ENABLED(CONFIG_KRETPROBES)
    n = scnprintf(buf, PAGE_SIZE,
                  "enabled=%d version=%d osrelease=%d version_signature=%d missed=%u release=%s\n",
                  pv_active, pv_version_ok, pv_osrel_ok, pv_vsig_ok,
                  READ_ONCE(pv_version_probe.nmissed),
                  rel[0] ? rel : "-");
#else
    n = scnprintf(buf, PAGE_SIZE, "enabled=0 unsupported=kretprobes\n");
#endif
    mutex_unlock(&pv_lock);
    return n;
}

static const struct kernel_param_ops pv_ops = { .set = pv_param_set, .get = pv_param_get };
static const struct kernel_param_ops pv_rel_ops = { .set = pv_rel_set, .get = pv_rel_get };
static const struct kernel_param_ops pv_ver_ops = { .set = pv_ver_set, .get = pv_ver_get };
static const struct kernel_param_ops pv_status_ops = { .get = pv_status_get };
module_param_cb(proc_view, &pv_ops, NULL, 0600);
MODULE_PARM_DESC(proc_view, "Rewrite /proc/version + osrelease views to match the uname spoof; default off");
module_param_cb(proc_view_release, &pv_rel_ops, NULL, 0600);
MODULE_PARM_DESC(proc_view_release, "release string returned by /proc/version and osrelease");
module_param_cb(proc_view_version, &pv_ver_ops, NULL, 0600);
MODULE_PARM_DESC(proc_view_version, "version string shown inside /proc/version parentheses");
module_param_cb(proc_view_status, &pv_status_ops, NULL, 0444);

int susfs_proc_view_init(void)
{
    int rc;
    mutex_lock(&pv_lock);
    pv_ready = true;
    rc = pv_set_locked(pv_requested);
    if (rc) {
        pv_requested = false;
        pr_warn("susfs_guard_lkm: proc_view activation failed %d; left disabled\n", rc);
    }
    mutex_unlock(&pv_lock);
    return 0;
}

void susfs_proc_view_exit(void)
{
    mutex_lock(&pv_lock);
    pv_set_locked(false);
    pv_ready = false;
    mutex_unlock(&pv_lock);
}
