obj-m := generic_pid_guard.o

# arm64 gained per-task stack canary in 5.11; below that the compiler emits a
# reference to __stack_chk_guard, which older/vendor loaders may fail to resolve.
PG_KERNEL_HAS_PER_TASK_GUARD := $(shell [ "$(VERSION)" -gt 5 ] && echo yes)
ifeq ($(VERSION),5)
PG_KERNEL_HAS_PER_TASK_GUARD := $(shell [ "$(PATCHLEVEL)" -ge 11 ] && echo yes)
endif
ifneq ($(PG_KERNEL_HAS_PER_TASK_GUARD),yes)
ccflags-y += -fno-stack-protector
endif
