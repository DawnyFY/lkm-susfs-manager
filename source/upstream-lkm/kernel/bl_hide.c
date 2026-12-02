// SPDX-License-Identifier: GPL-2.0
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/mutex.h>
#include <linux/kprobes.h>
#include <linux/seq_file.h>
#include <linux/string.h>
#include "bl_hide.h"

static DEFINE_MUTEX(bl_lock);
static bool bl_requested, bl_active, bl_ready;

#if IS_ENABLED(CONFIG_KRETPROBES)
#include "bl_hide_rewrite.h"

struct bl_context {
    struct seq_file *seq;
    size_t start;
};

static int bl_entry(struct kretprobe_instance *ri, struct pt_regs *regs)
{
    struct bl_context *ctx = (void *)ri->data;
    ctx->seq = (struct seq_file *)regs->regs[0]; /* AArch64 show(m, v). */
    if (!ctx->seq) return 1;
    ctx->start = ctx->seq->count;
    return 0;
}

static int bl_return(struct kretprobe_instance *ri, struct pt_regs *regs, int lines)
{
    struct bl_context *ctx = (void *)ri->data;
    struct seq_file *m = ctx->seq;
    size_t length;
    /* seq_read owns m->lock throughout show; no shared backing string is changed. */
    if (regs_return_value(regs) || seq_has_overflowed(m) || m->count < ctx->start)
        return 0;
    length = m->count - ctx->start;
    if (bl_hide_rewrite(m->buf + ctx->start, &length, m->size - ctx->start, lines) < 0)
        m->count = m->size; /* Ask seq_read to grow and regenerate, never return a partial view. */
    else
        m->count = ctx->start + length;
    return 0;
}

static int bl_cmdline_return(struct kretprobe_instance *ri, struct pt_regs *regs)
{
    return bl_return(ri, regs, 0);
}

static int bl_bootconfig_return(struct kretprobe_instance *ri, struct pt_regs *regs)
{
    return bl_return(ri, regs, 1);
}

/* /proc/device-tree is a symlink to /sys/firmware/devicetree/base, and a property is served by
 * of_node_property_read() -> memory_read_from_buffer().  Neither of_node_property_read nor
 * of_find_node_by_path is guaranteed to be in kallsyms on vendor kernels, but
 * memory_read_from_buffer is, so the rewrite happens on the buffer it just filled: no device-tree
 * memory is written, and a missing symbol means the hook is simply not installed - not a call to
 * address 0, which is what put a device in a boot loop once. */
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
    return c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == 0;
}

/* Same-length-in, same-length-out: a shorter value shifts the tail left and the bytes freed at
 * the end become spaces, so no offset into the buffer becomes invalid. */
static void bl_dt_rewrite(char *buf, size_t len)
{
    size_t r, i;

    for (r = 0; r < ARRAY_SIZE(bl_dt_rules); r++) {
        const char *key = bl_dt_rules[r].key;
        const char *val = bl_dt_rules[r].value;
        size_t klen = strlen(key), vlen = strlen(val);

        for (i = 0; i + klen + 1 < len; i++) {
            size_t start, end, oldlen, shift;

            if (memcmp(buf + i, key, klen) || buf[i + klen] != '=')
                continue;
            start = i + klen + 1;
            for (end = start; end < len && !bl_dt_is_space(buf[end]); end++)
                ;
            if (end <= start)
                break;
            oldlen = end - start;
            if (vlen == oldlen) {
                memcpy(buf + start, val, vlen);
            } else if (vlen < oldlen) {
                shift = oldlen - vlen;
                memcpy(buf + start, val, vlen);
                memmove(buf + start + vlen, buf + end, len - end);
                memset(buf + len - shift, ' ', shift);
            }
            break;
        }
    }
}

struct bl_mrb_ctx {
    char *to;
};

static int bl_mrb_entry(struct kretprobe_instance *ri, struct pt_regs *regs)
{
    struct bl_mrb_ctx *c = (void *)ri->data;

    c->to = (char *)regs->regs[0];
    return 0;
}

static int bl_mrb_return(struct kretprobe_instance *ri, struct pt_regs *regs)
{
    struct bl_mrb_ctx *c = (void *)ri->data;
    long ret = (long)regs_return_value(regs);
    size_t scan, i;
    bool interesting = false;

    if (!c->to || ret < 16)
        return 0;
    /* The kernel command line does not start with androidboot (console= and early params come
     * first), so the filter is a bounded scan for the prefix rather than a memcmp on the head.
     * The scan is capped: this handler runs on every sysfs binary read in the system. */
    scan = min_t(size_t, (size_t)ret, 8192);
    for (i = 0; i + 11 <= scan; i++) {
        if (c->to[i] == 'a' && !memcmp(c->to + i, "androidboot.", 12 > scan - i ? scan - i : 12)) {
            interesting = true;
            break;
        }
    }
    if (!interesting)
        return 0;
    bl_dt_rewrite(c->to, (size_t)ret);
    return 0;
}

static const struct kretprobe bl_mrb_template = {
    .kp.symbol_name = "memory_read_from_buffer",
    .entry_handler = bl_mrb_entry,
    .handler = bl_mrb_return,
    .data_size = sizeof(struct bl_mrb_ctx),
    .maxactive = 64,
};
static struct kretprobe bl_mrb;
static bool bl_dt_ok;

static const struct kretprobe bl_cmdline_template = {
    .kp.symbol_name = "cmdline_proc_show",
    .entry_handler = bl_entry,
    .handler = bl_cmdline_return,
    .data_size = sizeof(struct bl_context),
    .maxactive = 256,
};
static const struct kretprobe bl_bootconfig_template = {
    .kp.symbol_name = "boot_config_proc_show",
    .entry_handler = bl_entry,
    .handler = bl_bootconfig_return,
    .data_size = sizeof(struct bl_context),
    .maxactive = 256,
};
static struct kretprobe bl_cmdline, bl_bootconfig;
#endif

static int bl_set_locked(bool enable)
{
#if IS_ENABLED(CONFIG_KRETPROBES)
    int rc;
    if (enable == bl_active) { bl_requested = enable; return 0; }
    if (enable) {
        /* unregister retains addresses and DISABLED flags. Reset the entire
         * inactive probe before registering again, not just its resolved address. */
        bl_cmdline = bl_cmdline_template;
        bl_bootconfig = bl_bootconfig_template;
        rc = register_kretprobe(&bl_cmdline);
        if (rc) return rc;
        if (IS_ENABLED(CONFIG_BOOT_CONFIG)) {
            rc = register_kretprobe(&bl_bootconfig);
            if (rc) { unregister_kretprobe(&bl_cmdline); return rc; }
        }
        /* Optional: a kernel without memory_read_from_buffer keeps the other two views. */
        bl_mrb = bl_mrb_template;
        bl_dt_ok = (register_kretprobe(&bl_mrb) == 0);
        if (!bl_dt_ok)
            pr_info("susfs_guard_lkm: BL device-tree view unavailable on this kernel\n");
    } else {
        if (IS_ENABLED(CONFIG_BOOT_CONFIG)) unregister_kretprobe(&bl_bootconfig);
        if (bl_dt_ok) { unregister_kretprobe(&bl_mrb); bl_dt_ok = false; }
        unregister_kretprobe(&bl_cmdline);
    }
    bl_active = enable;
    bl_requested = enable;
    return 0;
#else
    if (enable) return -EOPNOTSUPP;
    bl_requested = false;
    return 0;
#endif
}

static int bl_param_set(const char *val, const struct kernel_param *kp)
{
    bool enable;
    int rc = kstrtobool(val, &enable);
    if (rc) return rc;
    mutex_lock(&bl_lock);
    if (!bl_ready) bl_requested = enable;
    else rc = bl_set_locked(enable);
    mutex_unlock(&bl_lock);
    return rc;
}

static int bl_param_get(char *buf, const struct kernel_param *kp)
{
    int n;
    mutex_lock(&bl_lock);
    n = scnprintf(buf, PAGE_SIZE, "%d\n", bl_requested);
    mutex_unlock(&bl_lock);
    return n;
}

static int bl_status_get(char *buf, const struct kernel_param *kp)
{
    int n;
    mutex_lock(&bl_lock);
#if IS_ENABLED(CONFIG_KRETPROBES)
    n = scnprintf(buf, PAGE_SIZE,
                  "enabled=%d cmdline=%d bootconfig=%d devicetree=%d missed_cmdline=%d missed_bootconfig=%d\n",
                  bl_active, bl_active, bl_active && IS_ENABLED(CONFIG_BOOT_CONFIG), bl_dt_ok,
                  READ_ONCE(bl_cmdline.nmissed), READ_ONCE(bl_bootconfig.nmissed));
#else
    n = scnprintf(buf, PAGE_SIZE, "enabled=0 unsupported=kretprobes\n");
#endif
    mutex_unlock(&bl_lock);
    return n;
}

static const struct kernel_param_ops bl_ops = { .set = bl_param_set, .get = bl_param_get };
static const struct kernel_param_ops bl_status_ops = { .get = bl_status_get };
module_param_cb(kernel_bl_hide, &bl_ops, NULL, 0600);
MODULE_PARM_DESC(kernel_bl_hide, "Experimental global proc BL view; default off; not hardware attestation");
module_param_cb(kernel_bl_hide_status, &bl_status_ops, NULL, 0444);

int susfs_bl_hide_init(void)
{
    int rc;
    mutex_lock(&bl_lock);
    bl_ready = true;
    rc = bl_set_locked(bl_requested);
    if (rc) {
        bl_requested = false;
        pr_warn("susfs_guard_lkm: BL proc filter activation failed %d; left disabled\n", rc);
    }
    mutex_unlock(&bl_lock);
    /* The control layer stays initialized even when its optional probes fail,
     * so a later successful sysfs retry still receives unload cleanup. */
    return 0;
}

void susfs_bl_hide_exit(void)
{
    mutex_lock(&bl_lock);
    bl_set_locked(false);
    bl_ready = false;
    mutex_unlock(&bl_lock);
}
