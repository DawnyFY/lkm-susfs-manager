# susfs - SUSFS loadable kernel module (LKM)
#
# Build against DDK kernel headers (same image that builds kernelsu.ko):
#   make -C $KDIR M=$PWD ARCH=arm64 CC=clang LLVM=1 LLVM_IAS=1 modules
#
# Only the shipping module is built, and this objs list is the whole of it: the probe/test
# modules that were used while working the hooks out are not in this tree any more.

obj-m += susfs_guard_lkm.o

susfs_guard_lkm-objs := bl_hide.o susfs_main.o susfs_main_data.o susfs_main_phys.o patch_memory.o symbol_resolver.o lsm_hook.o susfs_hook_engine.o susfs_hooks.o \
              susfs_uname.o susfs_uname_data.o susfs_uname_policy.o susfs_uname_phys.o \
              susfs_kstat.o sus_map.o sus_path.o sus_mount.o \
              spoof_cmdline.o spoof_cmdline_data.o spoof_cmdline_policy.o spoof_cmdline_phys.o susfs_open_redirect.o susfs_enable_log.o susfs_enable_log_data.o susfs_enable_log_policy.o susfs_enable_log_phys.o \
              susfs_avc_spoof.o susfs_avc_data.o susfs_avc_policy.o susfs_supercall.o susfs_supercall_data.o susfs_supercall_policy.o susfs_supercall_phys.o susfs_hide_syms.o \
              susfs_hide_data.o susfs_hide_policy.o susfs_hide_phys.o imports_guard.o \
              ksu_umount_gate.o ksu_umount_gate_data.o ksu_allow_gate.o ksu_allow_gate_data.o susfs_fp_hook.o susfs_opath.o susfs_opath_data.o susfs_opath_phys.o susfs_or_entry.o susfs_or_entry_data.o susfs_or_entry_phys.o \
              susfs_create_gate.o susfs_create_vfs.o susfs_create_data.o susfs_create_policy.o \
              sus_mount_identity.o sus_mount_identity_data.o sus_mount_identity_logic.o sus_mount_idmap.o sus_mount_prefix.o sus_mount_policy.o sus_mount_view.o sus_mount_ns_iter.o \
              fsnotify_lifetime.o btf_layout.o sus_dirent.o susfs_dirent_data.o susfs_dirent_policy.o susfs_dirent_phys.o susfs_vfs_stub.o susfs_hide_stub.o susfs_lookup_stub.o

# 属性区重写层总是编进来，但它在 init 时用 kallsyms 自查所需符号；缺任何一个就自我禁用。
# 这样一份通用 .ko 在任何 5.10~6.18 上都能加载，功能按内核实际能力开关。
susfs_guard_lkm-objs += spoof_prop.o
# /proc 视图重写层（/proc/version、osrelease、version_signature）：同样是编译期常驻、
# 运行时按 kallsyms 自查符号，缺符号只少一个视图。
susfs_guard_lkm-objs += proc_view.o

susfs_guard_lkm-objs += kallrecon/lib/core.o kallrecon/lib/access.o kallrecon/lib/discover.o \
              kallrecon/lib/symbol.o kallrecon/lib/slide.o kallrecon/lib/fastboot.o \
              kallrecon/lib/hint.o kallrecon/lib/variant.o kallrecon/lib/anchor.o


# Never KASAN-instrument this module.  The runtime helpers such changes need
# (__asan_loadN_noabort / __asan_storeN_noabort / __kasan_check_read/write) live only
# in a kernel built with CONFIG_KASAN and are not exported to modules, so a module
# carrying them dies at load time with "Unknown symbol __asan_load8_noabort".
# Measured on 5.10: the tree had CONFIG_KASAN=y, the module came out with 14
# unresolved strong symbols, the loader reported "resolved 121/135" and refused it.
# KCFLAGS=-fno-sanitize=kernel-address does NOT fix this (tried: symbol count and
# module size were unchanged) because the instrumentation comes from CFLAGS_KASAN.
# KASAN_SANITIZE is the kbuild-supported per-directory switch (scripts/Makefile.lib).
KASAN_SANITIZE := n

susfs_guard_lkm-objs += HooKern/hk.o HooKern/hk_ksym.o HooKern/hk_patch.o HooKern/hk_flush.o \
              HooKern/hk_inline.o

# HooKern hook engine (patch + inline for the s_show/m_show experiment).
ccflags-y += -I$(src)/HooKern
ccflags-y += -DHK_NO_KPROBE -DHK_NO_KRETPROBE -DHK_NO_PTR -DHK_NO_SIGHOOK -DHK_NO_REDIR
# HooKern resolves and calls its own function pointers at run time; KCFI cannot
# type-check those intentionally raw calls.  Keep the module-local wrappers
# __nocfi and build only the third-party engine objects without KCFI.
CFLAGS_hk.o := -fno-sanitize=cfi
CFLAGS_hk_ksym.o := -fno-sanitize=cfi
CFLAGS_hk_patch.o := -fno-sanitize=cfi
CFLAGS_hk_inline.o := -fno-sanitize=cfi

# The dcache/icache flush helper is NOT picked at build time any more: which spelling a kernel
# carries is not decided by its version number (a vendor kernel can keep the pre-5.14 name, measured
# on a Samsung 5.x kernel), so kernel/patch_memory.c resolves it by name at run time.  Building with
# 5.14+ headers used to leave an undefined dcache_clean_inval_poc that such a kernel then refused to
# resolve, i.e. the module could not load at all.
#
# `srctree` is set only when kbuild reaches this file (make -C $KDIR M=$PWD ...).  The check for
# it used to be a parse-time $(error), which aborted make before any goal was chosen and so made
# the `all:` entry point below - and KDIR's default - unreachable.  It now lives in the `all:`
# recipe, i.e. it fires when the build is actually attempted.
KSU_SRCTREE_MISSING := $(if $(srctree),0,1)

# Match SukiSU's build flags: upstream code declares after statements and
# casts symbol addresses (unsigned long) to function pointers.
ccflags-y += -Wno-strict-prototypes -Wno-int-conversion -Wno-gcc-compat -Wno-missing-prototypes
ccflags-y += -Wno-declaration-after-statement -Wno-unused-function

# fs/mount.h (struct mount + real_mount) is a private header; its includes are
# all public, so -I$(srctree)/fs is enough to reach it via #include "mount.h".
ccflags-y += -I$(srctree)/fs

# Stack protector: arm64 got its per-task canary (read from sp_el0, no symbol involved) in 5.11,
# and the module inherits the kernel's mode.  Below that the kernel uses the global
# __stack_chk_guard, which the module then references - and that is the name `ksud insmod` cannot
# resolve (its kallsyms walk stops at the first record that is not three fields, while the bundled
# susfs_insmod reads the file to the end and does find it), so the load dies with
# "Unknown symbol __stack_chk_guard".  Nothing is lost where the kernel predates the canary: the
# guard would only protect this module's own stack.
KSU_KERNEL_HAS_PER_TASK_GUARD := $(shell [ "$(VERSION)" -gt 5 ] && echo yes)
ifeq ($(VERSION),5)
KSU_KERNEL_HAS_PER_TASK_GUARD := $(shell [ "$(PATCHLEVEL)" -ge 11 ] && echo yes)
endif
ifneq ($(KSU_KERNEL_HAS_PER_TASK_GUARD),yes)
ccflags-y += -fno-stack-protector
endif

# SELinux private headers are not needed: the LSM layer reaches SELinux through the live
# security_hook_heads / static_calls_table (see kernel/lsm_hook.c), not through ss/ or flask.h,
# so the -I lines that used to sit here "for when the feature lands" are gone with it.

KDIR ?= /lib/modules/$(shell uname -r)/build

all:
ifeq ($(KSU_SRCTREE_MISSING),1)
	@echo "srctree is not set - build this module through kbuild: make -C \$${KDIR} M=\$${PWD} modules" >&2
	@exit 1
else
	$(MAKE) -C $(KDIR) M=$(PWD) modules
endif

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean
