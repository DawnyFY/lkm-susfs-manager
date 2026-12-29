// SPDX-License-Identifier: GPL-2.0
/*
 * generic_pid_guard - hide parent PID (getppid() -> 1) for matched tasks.
 *
 * Primary backend ("fp"): replaces sys_call_table[__NR_getppid] (and the
 * matching compat entry when present) with a minimal wrapper using an O(1)
 * fast-reject check (UID min/max bounds + 128-bit ASCII comm[0] bitmask).
 * Non-target processes execute a few ALU/branch instructions with zero
 * kprobe/BRK/rethook overhead.
 *
 * Fallback backend ("kretprobe"): if FP arming is refused on a kernel, falls
 * back to kretprobe on __arm64_sys_getppid using the same fast-reject filter.
 *
 * When no target_uids and no target_comms are configured ("idle"), nothing is
 * registered.
 */
#include <linux/module.h>
#include <linux/kprobes.h>
#include <linux/sched.h>
#include <linux/cred.h>
#include <linux/string.h>
#include <linux/version.h>
#include <linux/atomic.h>
#include <linux/compiler.h>
#include <linux/ctype.h>
#include <linux/delay.h>
#include <linux/limits.h>
#include <linux/mm.h>
#include <linux/pgtable.h>
#include <linux/rcupdate.h>
#include <linux/stop_machine.h>
#include <asm/fixmap.h>
#include <asm/pgtable-hwdef.h>
#include <asm/pgtable-prot.h>
#include <asm/unistd.h>

#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 10, 0)
#error "requires Linux 5.10+"
#endif
#if !defined(CONFIG_ARM64)
#error "arm64 only"
#endif

#ifndef __nocfi
#define __nocfi
#endif

#define MAX_UID_RANGES 16
#define MAX_COMMS 16
#define COMM_LEN TASK_COMM_LEN
#define PG_WILDCARD_MIN_LEN 4
#define PG_WILDCARD_MIN_ALNUM 3

/* AArch32 EABI __NR_getppid */
#define PG_NR_COMPAT_GETPPID 64

/* BTI / PAC indirect-call landing pads */
#define PG_ARM64_BTI_C   0xd503245fu
#define PG_ARM64_BTI_JC  0xd50324dfu
#define PG_ARM64_PACIASP 0xd503233fu
#define PG_ARM64_PACIBSP 0xd503237fu

enum gp_mode_t {
	GP_MODE_IDLE = 0,
	GP_MODE_FP = 1,
	GP_MODE_KRETPROBE = 2,
};

struct uid_range {
	u32 lo, hi;
};

struct pg_pat {
	char str[COMM_LEN];
	u8 len;
	u8 is_prefix;
};

typedef long (*pg_syscall_fn_t)(const struct pt_regs *regs);

static struct uid_range uid_ranges[MAX_UID_RANGES];
static int n_uid_ranges;
static u32 uid_min = U32_MAX;
static u32 uid_max;

static struct pg_pat comms[MAX_COMMS];
static int n_comms;
static u64 comm_first_lo;
static u64 comm_first_hi;

static struct pg_pat excludes[MAX_COMMS];
static int n_excludes;
static u64 excl_first_lo;
static u64 excl_first_hi;

static int gp_mode = GP_MODE_IDLE;

/* Runtime-resolved kernel symbols (zero unexported link-time dependencies). */
static unsigned long (*pg_klp_fn)(const char *name);
static long (*pg_copy_from_nofault_fn)(void *dst, const void *src, size_t size);
static pg_syscall_fn_t *pg_sys_call_table;
static pg_syscall_fn_t *pg_compat_sys_call_table;
static struct mm_struct *pg_init_mm;
static void (*pg_set_fixmap_fn)(enum fixed_addresses idx, phys_addr_t phys, pgprot_t flags);
static long (*pg_copy_nofault_fn)(void *dst, const void *src, size_t size);
static void (*pg_dcache_new_fn)(unsigned long start, unsigned long end);
static void (*pg_dcache_old_fn)(void *addr, size_t size);
static void (*pg_sync_rcu_tasks_fn)(void);
static const bool *pg_use_ng_ptr;

static pg_syscall_fn_t orig_getppid;
static pg_syscall_fn_t orig_compat_getppid;
static bool fp_native_armed;
static bool fp_compat_armed;

static char param_uids[256] = "";
/* 0440: keep target UID/comm list unreadable to unprivileged processes. */
module_param_string(target_uids, param_uids, sizeof(param_uids), 0440);
MODULE_PARM_DESC(target_uids, "comma-separated UIDs/ranges, e.g. 99000-99999,10516");

static char param_comms[512] = "";
module_param_string(target_comms, param_comms, sizeof(param_comms), 0440);
MODULE_PARM_DESC(target_comms, "comma-separated comm prefixes with optional *");

static char param_excludes[256] = "";
module_param_string(exclude_comms, param_excludes, sizeof(param_excludes), 0440);
MODULE_PARM_DESC(exclude_comms, "comma-separated exact comms never matched (wildcards disallowed)");

static char param_backend_mode[16] = "auto";
module_param_string(backend_mode, param_backend_mode, sizeof(param_backend_mode), 0440);
MODULE_PARM_DESC(backend_mode, "requested hook backend: auto, fp, or kretprobe");

static char param_backend[16] = "idle";
module_param_string(backend, param_backend, sizeof(param_backend), 0440);
MODULE_PARM_DESC(backend, "active hook backend: idle, fp, or kretprobe");

static void set_backend(const char *name)
{
	size_t n = strlen(name);
	if (n >= sizeof(param_backend))
		n = sizeof(param_backend) - 1;
	memcpy(param_backend, name, n);
	param_backend[n] = '\0';
}

/* ---- __nocfi wrappers for resolved kernel function pointers ---- */

static __nocfi noinline unsigned long pg_sym(const char *name)
{
	if (!pg_klp_fn)
		return 0;
	return pg_klp_fn(name);
}

static __nocfi noinline void pg_call_set_fixmap(enum fixed_addresses idx,
						phys_addr_t phys, pgprot_t flags)
{
	pg_set_fixmap_fn(idx, phys, flags);
}

static __nocfi noinline long pg_call_copy_nofault(void *dst, const void *src, size_t size)
{
	return pg_copy_nofault_fn(dst, src, size);
}

static __nocfi noinline long pg_call_copy_from_nofault(void *dst, const void *src, size_t size)
{
	return pg_copy_from_nofault_fn(dst, src, size);
}

static __nocfi noinline void pg_flush_dcache(unsigned long start, size_t sz)
{
	if (pg_dcache_new_fn)
		pg_dcache_new_fn(start, start + sz);
	else if (pg_dcache_old_fn)
		pg_dcache_old_fn((void *)start, sz);
}

static __nocfi noinline void pg_call_sync_rcu_tasks(void (*fn)(void))
{
	fn();
}

static int resolve_klp(void)
{
	struct kprobe kp;
	int rc;

	if (pg_klp_fn)
		return 0;

	memset(&kp, 0, sizeof(kp));
	kp.symbol_name = "kallsyms_lookup_name";
	rc = register_kprobe(&kp);
	if (rc < 0) {
		pr_warn("generic_pid_guard: kprobe kallsyms_lookup_name failed %d\n", rc);
		return rc;
	}
	pg_klp_fn = (void *)kp.addr;
	unregister_kprobe(&kp);
	if (!pg_klp_fn)
		return -ENOENT;

	pg_copy_from_nofault_fn = (void *)pg_sym("copy_from_kernel_nofault");
	if (!pg_copy_from_nofault_fn)
		pg_copy_from_nofault_fn = (void *)pg_sym("probe_kernel_read");
	return 0;
}

static int resolve_fp_syms(void)
{
	int rc;

	rc = resolve_klp();
	if (rc)
		return rc;

	pg_sys_call_table = (pg_syscall_fn_t *)pg_sym("sys_call_table");
	pg_compat_sys_call_table = (pg_syscall_fn_t *)pg_sym("compat_sys_call_table");
	pg_init_mm = (struct mm_struct *)pg_sym("init_mm");
	pg_set_fixmap_fn = (void *)pg_sym("__set_fixmap");
	pg_copy_nofault_fn = (void *)pg_sym("copy_to_kernel_nofault");
	if (!pg_copy_nofault_fn)
		pg_copy_nofault_fn = (void *)pg_sym("probe_kernel_write");
	pg_dcache_new_fn = (void *)pg_sym("dcache_clean_inval_poc");
	pg_dcache_old_fn = (void *)pg_sym("__flush_dcache_area");
	pg_sync_rcu_tasks_fn = (void *)pg_sym("synchronize_rcu_tasks");
	pg_use_ng_ptr = (const bool *)pg_sym("arm64_use_ng_mappings");

	if (!pg_sys_call_table || !pg_init_mm || !pg_set_fixmap_fn ||
	    !pg_copy_nofault_fn || (!pg_dcache_new_fn && !pg_dcache_old_fn)) {
		pr_warn("generic_pid_guard: missing sym (sct=%d mm=%d fixmap=%d copy=%d dcache=%d)\n",
			!!pg_sys_call_table, !!pg_init_mm, !!pg_set_fixmap_fn,
			!!pg_copy_nofault_fn, !!(pg_dcache_new_fn || pg_dcache_old_fn));
		return -ENOENT;
	}
	return 0;
}

static int pg_verify_task_layout(void)
{
	const struct cred *rc = NULL;
	const struct cred *c = NULL;
	kuid_t uid, euid, fsuid;
	char comm_buf[TASK_COMM_LEN];
	size_t i, clen;

	if (!pg_copy_from_nofault_fn) {
		pr_warn("generic_pid_guard: copy_from_kernel_nofault unavailable, skipping ABI self-check\n");
		return 0;
	}

	if (pg_call_copy_from_nofault(&rc, &current->real_cred, sizeof(rc)) ||
	    pg_call_copy_from_nofault(&c, &current->cred, sizeof(c))) {
		pr_err("generic_pid_guard: task_struct/cred ABI layout mismatch (cred ptr fault)\n");
		return -EINVAL;
	}

	if (!rc || !c || rc != c ||
	    (unsigned long)c < PAGE_OFFSET ||
	    ((unsigned long)c & (sizeof(void *) - 1)) != 0) {
		pr_err("generic_pid_guard: task_struct/cred ABI layout mismatch (real_cred=%px cred=%px)\n",
		       rc, c);
		return -EINVAL;
	}

	if (pg_call_copy_from_nofault(&uid, &c->uid, sizeof(uid)) ||
	    pg_call_copy_from_nofault(&euid, &c->euid, sizeof(euid)) ||
	    pg_call_copy_from_nofault(&fsuid, &c->fsuid, sizeof(fsuid))) {
		pr_err("generic_pid_guard: task_struct/cred ABI layout mismatch (uid read fault)\n");
		return -EINVAL;
	}

	if (uid.val != 0 || euid.val != 0 || fsuid.val != 0) {
		pr_err("generic_pid_guard: task_struct/cred ABI layout mismatch (uid=%u euid=%u fsuid=%u)\n",
		       uid.val, euid.val, fsuid.val);
		return -EINVAL;
	}

	memset(comm_buf, 0, sizeof(comm_buf));
	if (pg_call_copy_from_nofault(comm_buf, current->comm, sizeof(comm_buf))) {
		pr_err("generic_pid_guard: task_struct/cred ABI layout mismatch (comm read fault)\n");
		return -EINVAL;
	}

	clen = strnlen(comm_buf, TASK_COMM_LEN);
	if (clen == 0 || clen >= TASK_COMM_LEN) {
		pr_err("generic_pid_guard: task_struct/cred ABI layout mismatch (comm len=%zu)\n",
		       clen);
		return -EINVAL;
	}
	for (i = 0; i < clen; i++) {
		unsigned char ch = (unsigned char)comm_buf[i];

		if (ch < 0x20 || ch > 0x7e) {
			pr_err("generic_pid_guard: task_struct/cred ABI layout mismatch (comm byte 0x%02x)\n",
			       ch);
			return -EINVAL;
		}
	}

	pr_info("generic_pid_guard: task_struct ABI check ok (comm=%s)\n", comm_buf);
	return 0;
}

/* ---- Config parsing & O(1) fast-reject precomputation ---- */

static void mask_add_char(u8 c, u64 *lo, u64 *hi)
{
	if (c < 64)
		*lo |= (1ULL << c);
	else if (c < 128)
		*hi |= (1ULL << (c - 64));
}

static __always_inline bool char_in_mask(u8 c, u64 lo, u64 hi)
{
	if (c < 64)
		return (lo & (1ULL << c)) != 0;
	if (c < 128)
		return (hi & (1ULL << (c - 64))) != 0;
	return true;
}

static bool pg_wildcard_prefix_ok(const char *s, size_t len)
{
	static const char * const generic_prefixes[] = {
		"com", "org", "net", "app", "android", "system",
		"vendor", "zygote", "kworker", "init", "binder",
		"media", "thread", "surface",
	};
	char base[TASK_COMM_LEN];
	size_t i, alnum = 0, blen;

	if (len < PG_WILDCARD_MIN_LEN || len >= TASK_COMM_LEN)
		return false;
	for (i = 0; i < len; i++) {
		unsigned char c = (unsigned char)s[i];

		if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
		    (c >= '0' && c <= '9'))
			alnum++;
		base[i] = (char)tolower(c);
	}
	if (alnum < PG_WILDCARD_MIN_ALNUM)
		return false;
	blen = len;
	while (blen > 0 && (base[blen - 1] == '.' || base[blen - 1] == '_' ||
			    base[blen - 1] == '-' || base[blen - 1] == '/' ||
			    base[blen - 1] == ':'))
		blen--;
	base[blen] = '\0';
	for (i = 0; i < ARRAY_SIZE(generic_prefixes); i++) {
		if (!strcmp(base, generic_prefixes[i]))
			return false;
	}
	return true;
}

static int parse_list(const char *s, struct pg_pat out[], int max,
		      u64 *mask_lo, u64 *mask_hi, bool allow_wildcard)
{
	int n = 0;

	*mask_lo = 0;
	*mask_hi = 0;
	while (*s && n < max) {
		const char *comma = strchr(s, ',');
		size_t len = comma ? (size_t)(comma - s) : strlen(s);
		bool prefix = false;
		bool skip = false;

		while (len && (*s == ' ' || *s == '\t')) {
			s++;
			len--;
		}
		while (len && (s[len - 1] == ' ' || s[len - 1] == '\t'))
			len--;
		if (len) {
			if (!allow_wildcard) {
				if (memchr(s, '*', len)) {
					pr_warn("generic_pid_guard: ignoring wildcard in non-wildcard list '%.*s'\n",
						(int)len, s);
					skip = true;
				}
			} else if (s[len - 1] == '*') {
				if (len == 1 || memchr(s, '*', len - 1)) {
					pr_warn("generic_pid_guard: ignoring invalid wildcard '%.*s'\n",
						(int)len, s);
					skip = true;
				} else {
					prefix = true;
					len--;
					if (len >= TASK_COMM_LEN || !pg_wildcard_prefix_ok(s, len)) {
						pr_warn("generic_pid_guard: ignoring overly broad wildcard '%.*s*'\n",
							(int)len, s);
						skip = true;
					}
				}
			} else if (memchr(s, '*', len)) {
				pr_warn("generic_pid_guard: ignoring invalid wildcard '%.*s'\n",
					(int)len, s);
				skip = true;
			}
		}
		if (!skip && len >= TASK_COMM_LEN)
			len = TASK_COMM_LEN - 1;
		/* Empty pattern (including bare "*") matches nothing. */
		if (!skip && len) {
			memcpy(out[n].str, s, len);
			out[n].str[len] = '\0';
			out[n].len = (u8)len;
			out[n].is_prefix = prefix ? 1 : 0;
			mask_add_char((u8)out[n].str[0], mask_lo, mask_hi);
			n++;
		}
		if (!comma)
			break;
		s = comma + 1;
	}
	return n;
}

static int parse_uids(const char *s)
{
	int n = 0;

	uid_min = U32_MAX;
	uid_max = 0;
	while (*s && n < MAX_UID_RANGES) {
		char *end;
		unsigned long lo, hi;

		while (*s == ' ' || *s == '\t')
			s++;
		if (!*s)
			break;
		lo = simple_strtoul(s, &end, 10);
		if (end == s)
			break;
		hi = lo;
		if (*end == '-') {
			s = end + 1;
			while (*s == ' ' || *s == '\t')
				s++;
			hi = simple_strtoul(s, &end, 10);
			if (end == s)
				break;
		}
		if (lo <= U32_MAX && hi <= U32_MAX && hi >= lo) {
			u32 u_lo = (u32)lo;
			u32 u_hi = (u32)hi;

			uid_ranges[n].lo = u_lo;
			uid_ranges[n].hi = u_hi;
			if (u_lo < uid_min)
				uid_min = u_lo;
			if (u_hi > uid_max)
				uid_max = u_hi;
			n++;
		}
		while (*end == ' ' || *end == '\t')
			end++;
		if (*end == ',')
			s = end + 1;
		else
			break;
	}
	return n;
}

static __always_inline bool pat_match(const char *comm, const struct pg_pat *p)
{
	if (comm[0] != p->str[0])
		return false;
	if (p->is_prefix)
		return strncmp(comm, p->str, p->len) == 0;
	return strcmp(comm, p->str) == 0;
}

static noinline bool is_target_slow(u32 uid, u8 c0, bool uid_hit, bool comm_maybe)
{
	const char *comm = current->comm;
	int i;

	if (n_excludes && char_in_mask(c0, excl_first_lo, excl_first_hi)) {
		for (i = 0; i < n_excludes; i++) {
			if (pat_match(comm, &excludes[i]))
				return false;
		}
	}
	if (uid_hit) {
		for (i = 0; i < n_uid_ranges; i++) {
			if (uid >= uid_ranges[i].lo && uid <= uid_ranges[i].hi)
				return true;
		}
	}
	if (comm_maybe) {
		for (i = 0; i < n_comms; i++) {
			if (pat_match(comm, &comms[i]))
				return true;
		}
	}
	return false;
}

static __always_inline bool is_target_fast(void)
{
	u32 uid = current_uid().val;
	u8 c0 = (u8)current->comm[0];
	bool uid_hit = (n_uid_ranges > 0 && uid >= uid_min && uid <= uid_max);
	bool comm_maybe = (n_comms > 0 && char_in_mask(c0, comm_first_lo, comm_first_hi));

	if (likely(!uid_hit && !comm_maybe))
		return false;
	return is_target_slow(uid, c0, uid_hit, comm_maybe);
}

/* ---- Read-only .rodata pointer patching (fixmap + stop_machine) ---- */

static pgprot_t pg_fixmap_prot(void)
{
	pteval_t val = PTE_TYPE_PAGE | PTE_AF | PTE_SHARED | PTE_PXN | PTE_UXN |
		       PTE_DIRTY | PTE_WRITE | PTE_ATTRINDX(MT_NORMAL);

	if (pg_use_ng_ptr && READ_ONCE(*pg_use_ng_ptr))
		val |= PTE_NG;
	return __pgprot(val);
}

static unsigned long pg_phys_from_virt(unsigned long addr, int *err)
{
	struct mm_struct *mm = pg_init_mm;
	pgd_t *pgd;
	p4d_t *p4d;
	pud_t *pud;
	pmd_t *pmd;
	pte_t *pte;

	*err = 0;
	if (!mm)
		goto fail;

	pgd = pgd_offset(mm, addr);
	if (pgd_none(*pgd) || pgd_bad(*pgd))
		goto fail;

	p4d = p4d_offset(pgd, addr);
#if defined(p4d_leaf)
	if (p4d_leaf(*p4d))
		return __p4d_to_phys(*p4d) + (addr & ~P4D_MASK);
#endif
	if (p4d_none(*p4d) || p4d_bad(*p4d))
		goto fail;

	pud = pud_offset(p4d, addr);
#if defined(pud_leaf)
	if (pud_leaf(*pud))
		return __pud_to_phys(*pud) + (addr & ~PUD_MASK);
#endif
	if (pud_none(*pud) || pud_bad(*pud))
		goto fail;

	pmd = pmd_offset(pud, addr);
#if defined(pmd_leaf)
	if (pmd_leaf(*pmd))
		return __pmd_to_phys(*pmd) + (addr & ~PMD_MASK);
#endif
	if (pmd_none(*pmd) || pmd_bad(*pmd))
		goto fail;

	pte = pte_offset_kernel(pmd, addr);
	if (!pte || !pte_present(*pte))
		goto fail;

	return __pte_to_phys(*pte) + (addr & ~PAGE_MASK);

fail:
	*err = -ENOENT;
	return 0;
}

struct pg_patch_info {
	void *dst;
	const void *src;
	size_t len;
	int phy_err;
	atomic_t cpu_count;
};

static int pg_patch_nosync(struct pg_patch_info *pp)
{
	unsigned long p = (unsigned long)pp->dst;
	int phy_err;
	unsigned long phy;
	void *map;
	int ret;

	phy = pg_phys_from_virt(p, &phy_err);
	if (phy_err) {
		pp->phy_err = phy_err;
		return phy_err;
	}

	pg_call_set_fixmap(FIX_TEXT_POKE0, phy & PAGE_MASK, pg_fixmap_prot());
	map = (void *)(__fix_to_virt(FIX_TEXT_POKE0) + (phy & ~PAGE_MASK));
	ret = (int)pg_call_copy_nofault(map, pp->src, pp->len);
	pg_call_set_fixmap(FIX_TEXT_POKE0, 0, __pgprot(0));

	if (!ret)
		pg_flush_dcache(p, pp->len);
	return ret;
}

static int pg_patch_cb(void *arg)
{
	struct pg_patch_info *pp = arg;
	int ret = 0;
	int total = num_online_cpus();

	if (atomic_inc_return_acquire(&pp->cpu_count) == total) {
		ret = pg_patch_nosync(pp);
		atomic_inc_return_release(&pp->cpu_count);
	} else {
		while (atomic_read_acquire(&pp->cpu_count) <= total)
			cpu_relax();
		isb();
	}
	return ret;
}

static int pg_patch_ptr(pg_syscall_fn_t *slot, pg_syscall_fn_t new_val,
			pg_syscall_fn_t old_val)
{
	struct pg_patch_info info = {
		.dst = slot,
		.src = &new_val,
		.len = sizeof(new_val),
		.phy_err = 0,
		.cpu_count = ATOMIC_INIT(0),
	};
	int err;

	err = stop_machine(pg_patch_cb, &info, cpu_online_mask);
	if (info.phy_err)
		pr_err("generic_pid_guard: phys lookup failed for %px (%d)\n",
		       slot, info.phy_err);
	if (err)
		return err;
	if (READ_ONCE(*slot) != new_val) {
		struct pg_patch_info rb = {
			.dst = slot,
			.src = &old_val,
			.len = sizeof(old_val),
			.phy_err = 0,
			.cpu_count = ATOMIC_INIT(0),
		};
		stop_machine(pg_patch_cb, &rb, cpu_online_mask);
		if (rb.phy_err)
			pr_err("generic_pid_guard: rollback phys lookup failed for %px (%d)\n",
			       slot, rb.phy_err);
		pr_warn("generic_pid_guard: sys_call_table write did not stick\n");
		return -EIO;
	}
	return 0;
}

/* ---- BTI/PAC landing pad checks & syscall wrappers ---- */

static bool pg_has_landing_pad(const void *fn)
{
	u32 insn = 0;

	if (pg_copy_from_nofault_fn) {
		if (pg_call_copy_from_nofault(&insn, fn, sizeof(insn)))
			return false;
	} else {
		insn = READ_ONCE(*(const u32 *)fn);
	}
	switch (insn) {
	case PG_ARM64_BTI_C:
	case PG_ARM64_BTI_JC:
	case PG_ARM64_PACIASP:
	case PG_ARM64_PACIBSP:
		return true;
	default:
		return false;
	}
}

static __nocfi noinline long gp_wrap_getppid(const struct pt_regs *regs)
{
	pg_syscall_fn_t orig;

	asm volatile("hint #34" ::: "memory");
	if (unlikely(is_target_fast()))
		return 1;
	orig = READ_ONCE(orig_getppid);
	if (unlikely(!orig))
		return -ENOSYS;
	return orig(regs);
}

static __nocfi noinline long gp_wrap_compat_getppid(const struct pt_regs *regs)
{
	pg_syscall_fn_t orig;

	asm volatile("hint #34" ::: "memory");
	if (unlikely(is_target_fast()))
		return 1;
	orig = READ_ONCE(orig_compat_getppid);
	if (unlikely(!orig))
		return -ENOSYS;
	return orig(regs);
}

static bool pg_kcfi_match(const void *orig, const void *wrap, const char *label)
{
#if defined(CONFIG_CFI_CLANG) && LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)
	u32 old_cfi = 0, wrap_cfi = 0;

	if (!pg_sym("report_cfi_failure"))
		return true;
	if (!pg_copy_from_nofault_fn) {
		pr_warn("generic_pid_guard: %s kCFI check skipped -> refusing fp (no copy_from_kernel_nofault)\n",
			label);
		return false;
	}
	if (pg_call_copy_from_nofault(&old_cfi, (const u8 *)orig - 4, sizeof(old_cfi)) ||
	    pg_call_copy_from_nofault(&wrap_cfi, (const u8 *)wrap - 4, sizeof(wrap_cfi))) {
		pr_warn("generic_pid_guard: %s kCFI typeid read fault, refusing fp\n", label);
		return false;
	}
	if (old_cfi != wrap_cfi) {
		pr_warn("generic_pid_guard: %s kCFI typeid mismatch (kernel=0x%08x wrap=0x%08x), refusing fp\n",
			label, old_cfi, wrap_cfi);
		return false;
	}
	pr_info("generic_pid_guard: %s kCFI typeid verified (0x%08x)\n", label, old_cfi);
#else
	(void)orig;
	(void)wrap;
	(void)label;
#endif
	return true;
}

static int gp_arm_fp(void)
{
	pg_syscall_fn_t old;
	unsigned long sym_plain, sym_cfi;
	bool need_pad;
	int err;

	err = resolve_fp_syms();
	if (err)
		return err;

	old = READ_ONCE(pg_sys_call_table[__NR_getppid]);
	if (!old) {
		pr_warn("generic_pid_guard: native getppid entry is NULL\n");
		return -ENOENT;
	}
	if (old == gp_wrap_getppid) {
		pr_warn("generic_pid_guard: native entry already hooked\n");
		return -EINVAL;
	}

	sym_plain = pg_sym("__arm64_sys_getppid");
	sym_cfi = pg_sym("__arm64_sys_getppid.cfi_jt");
	if ((sym_plain || sym_cfi) &&
	    old != (pg_syscall_fn_t)sym_plain &&
	    old != (pg_syscall_fn_t)sym_cfi) {
		pr_warn("generic_pid_guard: native getppid entry mismatch (table=%px plain=%px cfi_jt=%px)\n",
			(void *)old, (void *)sym_plain, (void *)sym_cfi);
		return -EINVAL;
	}

#if defined(CONFIG_CFI_CLANG) && LINUX_VERSION_CODE < KERNEL_VERSION(6, 1, 0)
	if (pg_sym("__cfi_slowpath") || pg_sym("__cfi_slowpath_diag")) {
		if (!sym_cfi || old != (pg_syscall_fn_t)sym_cfi) {
			pr_warn("generic_pid_guard: LLVM CFI kernel entry is not .cfi_jt (table=%px cfi_jt=%px)\n",
				(void *)old, (void *)sym_cfi);
			return -EINVAL;
		}
	}
#endif

	need_pad = pg_has_landing_pad((const void *)old);
	if (need_pad && !pg_has_landing_pad((const void *)gp_wrap_getppid)) {
		pr_warn("generic_pid_guard: native wrapper lacks landing pad (0x%08x)\n",
			READ_ONCE(*(const u32 *)gp_wrap_getppid));
		return -EINVAL;
	}

	if (!pg_kcfi_match((const void *)old, (const void *)gp_wrap_getppid, "native"))
		return -EINVAL;

	/* Publish original pointer before exposing wrapper in sys_call_table. */
	WRITE_ONCE(orig_getppid, old);
	smp_wmb();

	err = pg_patch_ptr(&pg_sys_call_table[__NR_getppid], gp_wrap_getppid, old);
	if (err)
		return err;
	fp_native_armed = true;

	/* Arm AArch32 compat slot only if it points to the exact same handler. */
	if (pg_compat_sys_call_table) {
		pg_syscall_fn_t cold = READ_ONCE(pg_compat_sys_call_table[PG_NR_COMPAT_GETPPID]);

		if (cold == old && cold != gp_wrap_compat_getppid &&
		    (!need_pad || pg_has_landing_pad((const void *)gp_wrap_compat_getppid)) &&
		    pg_kcfi_match((const void *)cold, (const void *)gp_wrap_compat_getppid, "compat")) {
			WRITE_ONCE(orig_compat_getppid, cold);
			smp_wmb();
			if (pg_patch_ptr(&pg_compat_sys_call_table[PG_NR_COMPAT_GETPPID],
					 gp_wrap_compat_getppid, cold) == 0)
				fp_compat_armed = true;
		}
	}

	pr_info("generic_pid_guard: fp armed native=%d compat=%d\n",
		fp_native_armed ? 1 : 0, fp_compat_armed ? 1 : 0);
	return 0;
}

static void gp_disarm_fp(void)
{
	int err;

	if (fp_compat_armed && pg_compat_sys_call_table && orig_compat_getppid) {
		if (READ_ONCE(pg_compat_sys_call_table[PG_NR_COMPAT_GETPPID]) != gp_wrap_compat_getppid) {
			pr_warn("generic_pid_guard: compat getppid entry changed, skipping restore\n");
		} else {
			err = pg_patch_ptr(&pg_compat_sys_call_table[PG_NR_COMPAT_GETPPID],
					   orig_compat_getppid, gp_wrap_compat_getppid);
			if (err) {
				err = pg_patch_ptr(&pg_compat_sys_call_table[PG_NR_COMPAT_GETPPID],
						   orig_compat_getppid, gp_wrap_compat_getppid);
				if (err)
					pr_warn("generic_pid_guard: compat getppid restore failed %d\n", err);
			}
		}
	}
	fp_compat_armed = false;

	if (fp_native_armed && pg_sys_call_table && orig_getppid) {
		if (READ_ONCE(pg_sys_call_table[__NR_getppid]) != gp_wrap_getppid) {
			pr_warn("generic_pid_guard: native getppid entry changed, skipping restore\n");
		} else {
			err = pg_patch_ptr(&pg_sys_call_table[__NR_getppid],
					   orig_getppid, gp_wrap_getppid);
			if (err) {
				err = pg_patch_ptr(&pg_sys_call_table[__NR_getppid],
						   orig_getppid, gp_wrap_getppid);
				if (err)
					pr_warn("generic_pid_guard: native getppid restore failed %d\n", err);
			}
		}
	}
	fp_native_armed = false;

	synchronize_rcu();
	if (pg_sync_rcu_tasks_fn)
		pg_call_sync_rcu_tasks(pg_sync_rcu_tasks_fn);
	else
		msleep(50);
}

/* ---- Fallback backend: kretprobe ---- */

static int gp_ret(struct kretprobe_instance *ri, struct pt_regs *regs)
{
	if (unlikely(is_target_fast()))
		regs->regs[0] = 1;
	return 0;
}

static struct kretprobe gp_kr = {
	.kp.symbol_name = "__arm64_sys_getppid",
	.handler = gp_ret,
	.maxactive = 64,
};

/* Follow ARM64 LLVM-CFI jump-table stubs ([bti]; b <target>) to the real body
 * so kretprobe does not place BRK on a BTI landing pad / stub entry. */
static bool pg_prepare_kretprobe_target(struct kretprobe *kr)
{
	unsigned long addr, cur;
	bool followed = false;
	int hop;

	if (!kr || !kr->kp.symbol_name || !pg_copy_from_nofault_fn)
		return false;
	addr = pg_sym(kr->kp.symbol_name);
	if (!addr)
		return false;
	cur = addr;
	for (hop = 0; hop < 4; hop++) {
		u32 insn = 0, insn2 = 0;
		long disp;

		if (pg_call_copy_from_nofault(&insn, (const void *)cur, sizeof(insn)))
			break;
		if (insn == PG_ARM64_BTI_C || insn == 0xd503249fu || insn == PG_ARM64_BTI_JC) {
			if (pg_call_copy_from_nofault(&insn2, (const void *)(cur + 4),
						      sizeof(insn2)))
				break;
			if ((insn2 & 0xfc000000u) != 0x14000000u)
				break;
			disp = (long)(insn2 & 0x03ffffffu) << 2;
			if (disp & (1L << 27))
				disp |= ~((1L << 28) - 1);
			cur = cur + 4 + disp;
			followed = true;
			continue;
		}
		if ((insn & 0xfc000000u) == 0x14000000u) {
			disp = (long)(insn & 0x03ffffffu) << 2;
			if (disp & (1L << 27))
				disp |= ~((1L << 28) - 1);
			cur += disp;
			followed = true;
			continue;
		}
		break;
	}
	if (followed && cur != addr) {
		kr->kp.symbol_name = NULL;
		kr->kp.addr = (kprobe_opcode_t *)cur;
		pr_info("generic_pid_guard: kretprobe followed CFI stub %px -> %px\n",
			(void *)addr, (void *)cur);
		return true;
	}
	return false;
}

static int pg_arm_kretprobe(void)
{
	gp_kr.kp.symbol_name = "__arm64_sys_getppid";
	gp_kr.kp.addr = NULL;
	gp_kr.kp.flags = 0;
	pg_prepare_kretprobe_target(&gp_kr);
	return register_kretprobe(&gp_kr);
}

static int __init gp_init(void)
{
	const char *mode = param_backend_mode;
	int rc;

	n_uid_ranges = parse_uids(param_uids);
	n_comms = parse_list(param_comms, comms, MAX_COMMS,
			     &comm_first_lo, &comm_first_hi, true);
	n_excludes = parse_list(param_excludes, excludes, MAX_COMMS,
				&excl_first_lo, &excl_first_hi, false);
	pr_info("generic_pid_guard: ranges=%d comms=%d excludes=%d mode=%s\n",
		n_uid_ranges, n_comms, n_excludes, mode);

	if (n_uid_ranges == 0 && n_comms == 0) {
		set_backend("idle");
		pr_info("generic_pid_guard: no targets configured, idle\n");
		return 0;
	}

	if (strcmp(mode, "auto") && strcmp(mode, "fp") && strcmp(mode, "kretprobe")) {
		pr_warn("generic_pid_guard: invalid backend_mode '%s', defaulting to auto\n", mode);
		mode = "auto";
	}

	if (resolve_klp() == 0) {
		rc = pg_verify_task_layout();
		if (rc)
			return rc;
	} else {
		pr_warn("generic_pid_guard: kallsyms_lookup_name unavailable, skipping ABI self-check\n");
	}

	if (!strcmp(mode, "kretprobe")) {
		rc = pg_arm_kretprobe();
		if (rc) {
			pr_err("generic_pid_guard: kretprobe register failed %d\n", rc);
			return rc;
		}
		gp_mode = GP_MODE_KRETPROBE;
		set_backend("kretprobe");
		pr_info("generic_pid_guard: kretprobe armed (requested)\n");
		return 0;
	}

	rc = gp_arm_fp();
	if (rc == 0) {
		gp_mode = GP_MODE_FP;
		set_backend("fp");
		return 0;
	}

	if (!strcmp(mode, "fp")) {
		pr_err("generic_pid_guard: fp backend unavailable (%d) and backend_mode=fp\n", rc);
		return rc;
	}

	pr_warn("generic_pid_guard: fp backend unavailable (%d), falling back to kretprobe\n", rc);
	rc = pg_arm_kretprobe();
	if (rc) {
		pr_err("generic_pid_guard: kretprobe register failed %d\n", rc);
		return rc;
	}
	gp_mode = GP_MODE_KRETPROBE;
	set_backend("kretprobe");
	return 0;
}

static void __exit gp_exit(void)
{
	if (gp_mode == GP_MODE_FP)
		gp_disarm_fp();
	else if (gp_mode == GP_MODE_KRETPROBE)
		unregister_kretprobe(&gp_kr);
	gp_mode = GP_MODE_IDLE;
}

module_init(gp_init);
module_exit(gp_exit);
MODULE_LICENSE("GPL");
