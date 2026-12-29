// SPDX-License-Identifier: GPL-2.0
/* Kernel-side property rewriting - see spoof_prop.h for why this is done in the page cache. */
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/fs.h>
#include <linux/mm.h>
#include <linux/slab.h>
#include <linux/string.h>
#include <linux/dcache.h>
#include <linux/namei.h>
#include <linux/uaccess.h>
#include <linux/pagemap.h>
#include <linux/highmem.h>
#include <linux/version.h>
#include <linux/mutex.h>

#include "spoof_prop.h"
#include "symbol_resolver.h"

#ifndef __nocfi
#define __nocfi
#endif

/* 这一层用到的内核符号并非所有 GKI 都提供：6.6 android15 的 filp_open 不在模块可解析表里，
 * kernel_read 被保护。直接引用它们会让整个模块加载失败，所以在 init 时用 kallsyms 自查，
 * 缺一个就整层自我禁用 —— 一份通用 .ko 因此能在 5.10~6.18 任意内核上加载。 */
/* 类型必须来自内核自己的声明，不能手写：typeof() 不产生符号引用，因此仍然只靠 kallsyms
 * 解析地址，不会有未导出符号的加载问题。运行时解析的内核函数指针必须经 __nocfi noinline
 * 包装调用：5.10/5.15 LLVM CFI 会校验 vmlinux::__cfi_check 跳表（未取地址的符号不在表内，
 * 一调即 panic），6.1+ kCFI 也会在 OEM/魔改内核缺前导哈希时 trap。 */
static typeof(filp_open) *fn_filp_open;
static typeof(filp_close) *fn_filp_close;
static typeof(kernel_read) *fn_kernel_read;
static typeof(pagecache_get_page) *fn_pagecache_get_page;
#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 16, 0)
static typeof(__folio_put) *fn_folio_put;
#endif
#if LINUX_VERSION_CODE < KERNEL_VERSION(6, 1, 0)
static typeof(__put_page) *fn_page_put;
#endif
static const char *spoof_prop_missing;
static bool spoof_prop_ready;	/* 只有符号全部解析成功才允许被写入触发 */
/* forward: 惰性解析，第一次写参数时才调用 */
static int spoof_prop_resolve(void);

#define SP_LOG(fmt, ...) pr_info("susfs_guard_lkm: spoof_prop: " fmt, ##__VA_ARGS__)
#define SP_WARN(fmt, ...) pr_warn("susfs_guard_lkm: spoof_prop: " fmt, ##__VA_ARGS__)

static __nocfi noinline struct file *sp_call_filp_open(const char *path, int flags, umode_t mode)
{
	return fn_filp_open(path, flags, mode);
}

static __nocfi noinline int sp_call_filp_close(struct file *filp, fl_owner_t id)
{
	return fn_filp_close(filp, id);
}

static __nocfi noinline ssize_t sp_call_kernel_read(struct file *file, void *buf,
						    size_t count, loff_t *pos)
{
	return fn_kernel_read(file, buf, count, pos);
}

static __nocfi noinline struct page *sp_call_get_page_fast(struct address_space *mapping,
							   pgoff_t index)
{
	return fn_pagecache_get_page(mapping, index, 0, GFP_KERNEL);
}

#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 16, 0)
static __nocfi noinline void sp_call_folio_put(struct folio *f)
{
	fn_folio_put(f);
}
#endif

#if LINUX_VERSION_CODE < KERNEL_VERSION(6, 1, 0)
static __nocfi noinline void sp_call_page_put(struct page *pg)
{
	fn_page_put(pg);
}
#endif

#define open_file(path)		sp_call_filp_open((path), O_RDONLY, 0)
#define close_file(f)		sp_call_filp_close((f), NULL)
#define read_file(f, b, n, p)	sp_call_kernel_read((f), (b), (n), (p))
#define get_page_fast(map, idx)	sp_call_get_page_fast((map), (idx))

/* put_page() is inline and expands to a version-specific helper, so the layer drops the page
 * through whichever symbol this kernel actually exports. */
/* get_page()/pagecache_get_page() 拿到的引用必须先减、归零后才允许进入最终释放路径。
 * __folio_put()/__put_page() 都是"已经归零"之后才调用的最后一跳，直接调用会跳过一次
 * 引用计数递减：属性页同时被页缓存持有（还有它自己的引用），于是带着非零引用被释放，
 * 造成内存破坏 —— 真机上表现为一写 prop_spoof 就硬复位。这里按内核 put_page() 的真实
 * 语义先做 testzero。 */
static void drop_page(struct page *pg)
{
#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 16, 0)
	struct folio *f = page_folio(pg);

	if (folio_ref_sub_and_test(f, 1) && fn_folio_put)
		sp_call_folio_put(f);
	return;
#else
	pg = compound_head(pg);
	if (page_ref_dec_and_test(pg) && fn_page_put)
		sp_call_page_put(pg);
	return;
#endif
}

#define PROP_VALUE_MAX		92
#define PROP_SERIAL_LEN		4
#define PROP_INFO_HDR		(PROP_SERIAL_LEN + PROP_VALUE_MAX)

/* Values are configurable: config/prop_spoof.conf (flat key = value) may override any of them,
 * which is how this module is driven together with a certificate-replacing stack - the values
 * have to match what that stack actually signs, not what looks plausible.  A missing or
 * unreadable file keeps the built-in defaults (fail-open). */
struct prop_rule {
	const char *name;
	const char *key;
	const char *def_value;
	char value[96];		/* room for a 64-char sha256 digest */
};

static struct prop_rule prop_rules[] = {
	{ "ro.boot.verifiedbootstate",		"verifiedbootstate",	"green",	"green"		},
	{ "ro.boot.flash.locked",		"flash.locked",		"1",		"1"		},
	{ "ro.boot.vbmeta.device_state",	"vbmeta.device_state",	"locked",	"locked"	},
	{ "ro.boot.device_state",		"device_state",		"locked",	"locked"	},
	/* dm-verity status per partition, which an unlocked device reports as 2 ("not verified"). */
	{ "partition.system.verified",		"partition_verified",	"1",		"1"		},
	{ "partition.vendor.verified",		"partition_verified",	"1",		"1"		},
	{ "partition.product.verified",		"partition_verified",	"1",		"1"		},
	{ "partition.system_ext.verified",	"partition_verified",	"1",		"1"		},
	{ "partition.odm.verified",		"partition_verified",	"1",		"1"		},
	/* Alignment with the certificate the keystore layer signs.  Empty value = not configured,
	 * leave the property alone: a stack that publishes nothing must not get invented values. */
	{ "ro.boot.vbmeta.digest",			"vbmeta.digest",	"", "" },
	{ "ro.build.version.security_patch",		"security_patch",	"", "" },
	{ "ro.vendor.build.security_patch",		"vendor_patch",		"", "" },
	{ "ro.bootimage.build.version.security_patch",	"boot_patch",		"", "" },
	/* Device identity shown next to the certificate.  A keybox carries the manufacturer it was
	 * issued for in its RKP provisioning map, so a mismatch there is itself a finding. */
	{ "ro.product.manufacturer",		"manufacturer",		"", "" },
	{ "ro.product.vendor.manufacturer",	"manufacturer",		"", "" },
	{ "ro.product.odm.manufacturer",	"manufacturer",		"", "" },
};

/* Property areas that can hold the boot surface.  Absent areas are simply skipped. */
static const char *prop_areas[] = {
	"/dev/__properties__/u:object_r:bootloader_prop:s0",
	"/dev/__properties__/u:object_r:bootconfig_prop:s0",
	"/dev/__properties__/u:object_r:system_prop:s0",
	"/dev/__properties__/u:object_r:exported_system_prop:s0",
	"/dev/__properties__/u:object_r:verity_status_prop:s0",
	"/dev/__properties__/u:object_r:build_prop:s0",
	"/dev/__properties__/u:object_r:vendor_security_patch_level_prop:s0",
	"/dev/__properties__/u:object_r:default_prop:s0",
	"/dev/__properties__/u:object_r:serialno_prop:s0",
	"/dev/__properties__/u:object_r:vendor_default_prop:s0",
	"/dev/__properties__/u:object_r:build_vendor_prop:s0",
	"/dev/__properties__/u:object_r:build_odm_prop:s0",
	"/dev/__properties__/u:object_r:build_bootimage_prop:s0",
};

/* Local substring search: memmem() is not declared on every tree. */
static const u8 *prop_find(const u8 *hay, size_t hlen, const char *needle, size_t nlen)
{
	size_t i;

	if (!nlen || hlen < nlen)
		return NULL;
	for (i = 0; i + nlen <= hlen; i++) {
		if (hay[i] == (u8)needle[0] && !memcmp(hay + i, needle, nlen))
			return hay + i;
	}
	return NULL;
}

static bool prop_in_range(const u8 *buf, loff_t size, loff_t off, size_t len)
{
	return off >= 0 && off + (loff_t)len <= size;
}

/* Does the record this name points at look like a prop_info?  The name string also matches
 * inside the property trie, and rewriting there would corrupt it, so the value slot, its
 * printability and the name terminator are all checked first. */
static bool prop_record_ok(const u8 *buf, loff_t size, loff_t name_off, const char **cur)
{
	loff_t value_off = name_off - PROP_VALUE_MAX;
	size_t n;

	if (name_off < PROP_INFO_HDR || !prop_in_range(buf, size, name_off - PROP_INFO_HDR, PROP_INFO_HDR))
		return false;
	for (n = 0; n < PROP_VALUE_MAX; n++) {
		unsigned char c = buf[value_off + n];

		if (!c)
			break;
		if (c < 0x20 || c > 0x7e)
			return false;
	}
	if (n == 0 || n >= PROP_VALUE_MAX)
		return false;
	if (!prop_in_range(buf, size, name_off, 1) || buf[name_off] == 0)
		return false;
	{
		size_t max_name = min_t(size_t, 64, (size_t)(size - name_off));
		size_t name_len = strnlen((const char *)buf + name_off, max_name);

		if (name_len == 0 || name_len >= max_name)
			return false;
		if (!prop_in_range(buf, size, name_off, name_len + 1) || buf[name_off + name_len] != 0)
			return false;
	}
	*cur = buf + value_off;
	return true;
}

static int prop_patch_page_cache(struct file *f, u8 *buf, loff_t size, bool *page_changed,
				 unsigned int pages)
{
	struct address_space *mapping = file_inode(f)->i_mapping;
	unsigned int i;
	int written = 0;

	for (i = 0; i < pages; i++) {
		struct page *page;
		void *addr;
		size_t chunk, off_in_page;

		if (!page_changed[i])
			continue;
		page = get_page_fast(mapping, i);
		if (!page) {
			SP_WARN("page %u not in cache - skipped\n", i);
			continue;
		}
		off_in_page = (size_t)i << PAGE_SHIFT;
		chunk = min_t(size_t, PAGE_SIZE, (size_t)(size - off_in_page));
		addr = kmap(page);
		/* byte loop: no variable-size memcpy, so the KASAN interceptor (which references
		 * kasan_flag_enabled at link time) is not emitted - that symbol does not exist on
		 * production kernels, and an unresolved import fails the whole module load. */
		{
			size_t k;
			u8 *dst = (u8 *)addr;

			for (k = 0; k < chunk; k++)
				dst[k] = buf[off_in_page + k];
		}
		kunmap(page);
		SetPageDirty(page);
		drop_page(page);
		written++;
	}
	return written;
}

/* The module's own configuration dir first, then the integration file another stack writes. */
#define SPOOF_PROP_CFG		"/data/adb/modules/susfs_allinone/config/prop_spoof.conf"
#define SPOOF_PROP_CFG_ALT	"/data/adb/blcompat/targets.conf"

/* Flat "key = value" config.  Anything unparsable is ignored per key, so a typo in one line
 * cannot disable the rest. */
static void spoof_prop_load_one(const char *path)
{
	struct file *f;
	char *buf;
	loff_t size, pos = 0;
	char *line, *next;
	size_t i;

	f = open_file(path);
	if (IS_ERR(f))
		return;
	size = i_size_read(file_inode(f));
	if (size <= 0 || size > (64 << 10)) {
		close_file(f);
		return;
	}
	buf = kvmalloc(size + 1, GFP_KERNEL);
	if (!buf) {
		close_file(f);
		return;
	}
	if (read_file(f, buf, size, &pos) != size) {
		kvfree(buf);
		close_file(f);
		return;
	}
	buf[size] = 0;
	close_file(f);

	for (line = buf; line && *line; line = next) {
		char *eq, *k, *v, *end;

		next = strchr(line, '\n');
		if (next)
			*next++ = 0;
		if (*line == '#')
			continue;
		eq = strchr(line, '=');
		if (!eq)
			continue;
		*eq = 0;
		k = line;
		v = eq + 1;
		while (*k == ' ' || *k == '\t') k++;
		for (end = k + strlen(k); end > k && (end[-1] == ' ' || end[-1] == '\t'); end--)
			end[-1] = 0;
		while (*v == ' ' || *v == '\t') v++;
		for (end = v + strlen(v); end > v && (end[-1] == ' ' || end[-1] == '\t' || end[-1] == '\r'); end--)
			end[-1] = 0;
		if (!*k || !*v || strlen(v) >= sizeof(prop_rules[0].value))
			continue;
		{
			bool matched = false;

			for (i = 0; i < ARRAY_SIZE(prop_rules); i++) {
				/* No break: several properties share one config key (the three OEM
				 * manufacturer slots) and all of them have to receive the value. */
				if (!strcmp(k, prop_rules[i].key)) {
					/* 手写受限拷贝：strscpy 的变长版本会拉进 KASAN 拦截器 */
					size_t vi = 0;

					while (v[vi] && vi + 1 < sizeof(prop_rules[i].value)) {
						prop_rules[i].value[vi] = v[vi];
						vi++;
					}
					prop_rules[i].value[vi] = 0;
					matched = true;
				}
			}
			if (matched)
				SP_LOG("cfg %s = %s\n", k, v);
		}
	}
	kvfree(buf);
}

static void spoof_prop_reset_defaults(void)
{
	size_t i;

	for (i = 0; i < ARRAY_SIZE(prop_rules); i++) {
		const char *d = prop_rules[i].def_value ? prop_rules[i].def_value : "";
		size_t vi = 0;

		while (d[vi] && vi + 1 < sizeof(prop_rules[i].value)) {
			prop_rules[i].value[vi] = d[vi];
			vi++;
		}
		prop_rules[i].value[vi] = 0;
	}
}

static void spoof_prop_load_cfg(void)
{
	spoof_prop_reset_defaults();
	spoof_prop_load_one(SPOOF_PROP_CFG_ALT);
	spoof_prop_load_one(SPOOF_PROP_CFG);
}

/* 诊断开关：1=只打开, 2=+读取, 3=+解析, 4=完整改写。默认 4。低阶段提前返回不会触发
 * 页操作，崩溃点因此可以被逐步定位。 */
static int prop_stage = 4;

static int spoof_prop_area(const char *path)
{
	struct file *f;
	loff_t size, pos = 0;
	unsigned int pages, i;
	u8 *buf;
	bool *changed;
	int patched = 0, page_written;

	f = open_file(path);
	if (IS_ERR(f)) {
		return PTR_ERR(f);
	}

	size = i_size_read(file_inode(f));
	if (size <= 0 || size > (16 << 20)) {
		close_file(f);
		return -EINVAL;
	}
	if (prop_stage <= 1) { close_file(f); return 0; }
	buf = kvmalloc(size, GFP_KERNEL);
	if (!buf) {
		close_file(f);
		return -ENOMEM;
	}
	if (read_file(f, buf, size, &pos) != size) {
		kvfree(buf);
		close_file(f);
		return -EIO;
	}
	if (prop_stage <= 2) { kvfree(buf); close_file(f); return 0; }
	pages = DIV_ROUND_UP(size, PAGE_SIZE);
	changed = kvcalloc(pages, sizeof(bool), GFP_KERNEL);
	if (!changed) {
		kvfree(buf);
		close_file(f);
		return -ENOMEM;
	}

	for (i = 0; i < ARRAY_SIZE(prop_rules); i++) {
		const char *name = prop_rules[i].name;
		size_t nlen, vlen;
		loff_t off = 0;
		int hits = 0;

		if (!prop_rules[i].value[0])
			continue;	/* not configured - fail-open */
		nlen = strlen(name);
		vlen = strlen(prop_rules[i].value);

		while (off + (loff_t)nlen <= size) {
			const u8 *hit = prop_find(buf + off, size - off, name, nlen);
			loff_t name_off;
			const char *cur;

			if (!hit)
				break;
			name_off = (loff_t)(hit - buf);
			off = name_off + nlen;
			if (!prop_record_ok(buf, size, name_off, &cur))
				continue;
			if (vlen >= PROP_VALUE_MAX)
				continue;

			{
				u8 *slot = buf + name_off - PROP_VALUE_MAX;
				size_t k;

				for (k = 0; k < PROP_VALUE_MAX; k++)
					slot[k] = 0;
				for (k = 0; k < vlen; k++)
					slot[k] = (u8)prop_rules[i].value[k];
			}
			/* No serial bump on purpose: bumping is what leaves a footprint, and the
			 * value is patched before the framework starts, so nothing has cached the
			 * old string yet.  The original serial is kept bit for bit. */
			changed[(name_off - PROP_INFO_HDR) >> PAGE_SHIFT] = true;
			changed[(name_off - PROP_VALUE_MAX) >> PAGE_SHIFT] = true;
			if ((name_off >> PAGE_SHIFT) != ((name_off - PROP_VALUE_MAX) >> PAGE_SHIFT))
				changed[name_off >> PAGE_SHIFT] = true;
			hits++;
			patched++;
		}
		if (hits)
			SP_LOG("%s -> %s (%d)\n", name, prop_rules[i].value, hits);
	}

	SP_LOG("area %s: patched=%d pages=%u\n", path, patched, pages);
	if (prop_stage <= 3) { kvfree(changed); kvfree(buf); close_file(f); return patched; }
	page_written = patched ? prop_patch_page_cache(f, buf, size, changed, pages) : 0;
	kvfree(changed);
	kvfree(buf);
	close_file(f);

	if (patched)
		SP_LOG("%s: %d record(s) rewritten in %d page(s)\n", path, patched, page_written);
	return patched;
}

static int spoof_prop_apply(void)
{
	int i, total = 0, reachable = 0;

	spoof_prop_load_cfg();
	for (i = 0; i < ARRAY_SIZE(prop_areas); i++) {
		int rc = spoof_prop_area(prop_areas[i]);

		if (rc == -ENOENT)
			continue;
		reachable++;
		if (rc > 0)
			total += rc;
	}
	if (!total)
		SP_LOG("nothing patched (%d area(s) reachable)\n", reachable);
	else
		SP_LOG("applied, %d record(s)\n", total);
	return total;
}

static DEFINE_MUTEX(spoof_prop_lock);
static int spoof_prop_last;

static int spoof_prop_param_set(const char *val, const struct kernel_param *kp)
{
	bool enable;
	int rc = kstrtobool(val, &enable);

	if (rc)
		return rc;
	mutex_lock(&spoof_prop_lock);
	if (spoof_prop_resolve()) {
		mutex_unlock(&spoof_prop_lock);
		return -EOPNOTSUPP;	/* 该内核缺符号：整层不可用，写参数不会生效 */
	}
	if (enable)
		spoof_prop_last = spoof_prop_apply();
	else
		spoof_prop_last = 0;
	mutex_unlock(&spoof_prop_lock);
	return 0;
}

static int spoof_prop_param_get(char *buf, const struct kernel_param *kp)
{
	int n;

	mutex_lock(&spoof_prop_lock);
	n = scnprintf(buf, PAGE_SIZE, "%d\n", spoof_prop_last > 0 ? 1 : 0);
	mutex_unlock(&spoof_prop_lock);
	return n;
}

static int spoof_prop_status_get(char *buf, const struct kernel_param *kp)
{
	int n;

	mutex_lock(&spoof_prop_lock);
	n = scnprintf(buf, PAGE_SIZE, "records=%d\n", spoof_prop_ready ? spoof_prop_last : -1);
	mutex_unlock(&spoof_prop_lock);
	return n;
}

module_param_named(prop_spoof_stage, prop_stage, int, 0644);

static const struct kernel_param_ops spoof_prop_ops = {
	.set = spoof_prop_param_set,
	.get = spoof_prop_param_get,
};
static const struct kernel_param_ops spoof_prop_status_ops = { .get = spoof_prop_status_get };

module_param_cb(prop_spoof, &spoof_prop_ops, NULL, 0600);
MODULE_PARM_DESC(prop_spoof, "Rewrite the property areas to the configured boot surface; write 1 to re-apply");
module_param_cb(prop_spoof_status, &spoof_prop_status_ops, NULL, 0444);

static void *lookup(const char *name)
{
	unsigned long a = ksu_kallsyms_lookup_name(name);

	return a ? (void *)a : NULL;
}

int susfs_spoof_prop_init(void)
{
	/* 什么都不做：init 阶段不碰解析器、不碰任何内核接口，确保这一层不可能影响模块加载。
	 * 符号解析推迟到第一次写 prop_spoof 时进行；缺符号就返回 -EOPNOTSUPP。 */
	return 0;
}

static int spoof_prop_resolve(void)
{
	if (spoof_prop_ready)
		return 0;
	fn_filp_open = lookup("filp_open");
	if (!fn_filp_open) { spoof_prop_missing = "filp_open"; goto unavailable; }
	fn_filp_close = lookup("filp_close");
	if (!fn_filp_close) { spoof_prop_missing = "filp_close"; goto unavailable; }
	fn_kernel_read = lookup("kernel_read");
	if (!fn_kernel_read) { spoof_prop_missing = "kernel_read"; goto unavailable; }
	fn_pagecache_get_page = lookup("pagecache_get_page");
	if (!fn_pagecache_get_page) { spoof_prop_missing = "pagecache_get_page"; goto unavailable; }
#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 16, 0)
	fn_folio_put = lookup("__folio_put");
#endif
#if LINUX_VERSION_CODE < KERNEL_VERSION(6, 1, 0)
	fn_page_put = lookup("__put_page");
#endif
	/* 至少要有一种"最终释放"入口；6.1+ 只有 folio 入口，更早两者择一。 */
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)
	if (!fn_folio_put) { spoof_prop_missing = "__folio_put"; goto unavailable; }
#elif LINUX_VERSION_CODE >= KERNEL_VERSION(5, 16, 0)
	if (!fn_folio_put && !fn_page_put) { spoof_prop_missing = "__folio_put"; goto unavailable; }
#else
	if (!fn_page_put) { spoof_prop_missing = "__put_page"; goto unavailable; }
#endif
	spoof_prop_ready = true;
	return 0;

unavailable:
	/* 缺符号只是这一层不可用：主模块照常加载，其它层不受影响。 */
	pr_info("susfs_guard_lkm: spoof_prop: %s not resolvable on this kernel; layer disabled\n",
		spoof_prop_missing);
	return -EOPNOTSUPP;
}

void susfs_spoof_prop_exit(void)
{
}
