/* SPDX-License-Identifier: GPL-2.0-only */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/reboot.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/prctl.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysmacros.h>
#include <sys/wait.h>
#include <unistd.h>

#ifndef MODULE_INIT_IGNORE_MODVERSIONS
#define MODULE_INIT_IGNORE_MODVERSIONS 1
#endif
#ifndef MODULE_INIT_IGNORE_VERMAGIC
#define MODULE_INIT_IGNORE_VERMAGIC 2
#endif

static int fails = 0;

static void report(const char *name, int ok, const char *detail)
{
	if (ok) {
		printf("QEMU_PG PASS %s%s%s\n", name, detail && *detail ? ": " : "", detail ? detail : "");
	} else {
		printf("QEMU_PG FAIL %s%s%s\n", name, detail && *detail ? ": " : "", detail ? detail : "");
		fails++;
	}
	fflush(stdout);
}

static int read_param(const char *name, char *buf, size_t cap)
{
	char path[128];
	int fd;
	ssize_t n;

	snprintf(path, sizeof(path), "/sys/module/generic_pid_guard/parameters/%s", name);
	fd = open(path, O_RDONLY);
	if (fd < 0)
		return -errno;
	n = read(fd, buf, cap - 1);
	close(fd);
	if (n < 0)
		return -errno;
	buf[n] = '\0';
	while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r'))
		buf[--n] = '\0';
	return 0;
}

static int check_child(uid_t uid, const char *comm, int expect_one, const char *test_name)
{
	pid_t parent = getpid();
	pid_t pid = fork();
	int status = 0;
	char msg[160];

	if (pid < 0) {
		snprintf(msg, sizeof(msg), "fork failed errno=%d", errno);
		report(test_name, 0, msg);
		return -1;
	}
	if (pid == 0) {
		long got;
		if (prctl(PR_SET_NAME, comm, 0, 0, 0) != 0)
			_exit(10);
		if (uid != 0) {
			if (setgid(uid) != 0)
				_exit(11);
			if (setuid(uid) != 0)
				_exit(12);
		}
		got = syscall(SYS_getppid);
		if (expect_one) {
			if (got == 1)
				_exit(0);
			fprintf(stderr, "QEMU_PG DIAG %s uid=%u comm=%s got=%ld expect=1\n",
				test_name, (unsigned)uid, comm, got);
			_exit(20);
		} else {
			if (got == (long)parent)
				_exit(0);
			fprintf(stderr, "QEMU_PG DIAG %s uid=%u comm=%s got=%ld expect=%ld\n",
				test_name, (unsigned)uid, comm, got, (long)parent);
			_exit(21);
		}
	}
	if (waitpid(pid, &status, 0) < 0) {
		snprintf(msg, sizeof(msg), "waitpid errno=%d", errno);
		report(test_name, 0, msg);
		return -1;
	}
	if (WIFEXITED(status) && WEXITSTATUS(status) == 0) {
		snprintf(msg, sizeof(msg), "uid=%u comm=%s expect=%ld",
			 (unsigned)uid, comm, expect_one ? 1L : (long)parent);
		report(test_name, 1, msg);
		return 0;
	}
	if (WIFSIGNALED(status))
		snprintf(msg, sizeof(msg), "killed by signal %d", WTERMSIG(status));
	else
		snprintf(msg, sizeof(msg), "exit=%d", WEXITSTATUS(status));
	report(test_name, 0, msg);
	return -1;
}

static int load_ko(const char *params)
{
	int fd = open("/mod.ko", O_RDONLY);
	struct stat st;
	void *buf;
	ssize_t got = 0;
	int rc;

	if (fd < 0)
		return -errno;
	if (fstat(fd, &st) != 0 || st.st_size <= 0) {
		rc = -errno;
		close(fd);
		return rc ? rc : -EINVAL;
	}
	/* Try finit_module(flags=0) first; if rejected, try init_module with buffer. */
	rc = (int)syscall(SYS_finit_module, fd, params, 0);
	if (rc < 0) {
		int e1 = errno;
		buf = malloc((size_t)st.st_size);
		if (buf && lseek(fd, 0, SEEK_SET) == 0) {
			while (got < st.st_size) {
				ssize_t n = read(fd, (char *)buf + got, (size_t)(st.st_size - got));
				if (n <= 0) break;
				got += n;
			}
			if (got == st.st_size) {
				rc = (int)syscall(SYS_init_module, buf, (unsigned long)st.st_size, params);
				if (rc < 0)
					rc = -errno;
			} else {
				rc = -e1;
			}
			free(buf);
		} else {
			rc = -e1;
		}
		if (rc < 0)
			fprintf(stderr, "QEMU_PG DIAG finit0_errno=%d init_rc=%d\n", e1, rc);
	}
	close(fd);
	return rc;
}

static int unload_ko(void)
{
	int rc = (int)syscall(SYS_delete_module, "generic_pid_guard", 0);
	if (rc < 0)
		return -errno;
	return 0;
}

static void dump_pg_kmsg(void)
{
	char *buf = malloc(131072);
	int n;
	char *line, *nl;

	if (!buf)
		return;
	/* SYSLOG_ACTION_READ_ALL = 3 */
	n = (int)syscall(SYS_syslog, 3, buf, 131071);
	if (n <= 0) {
		free(buf);
		return;
	}
	buf[n] = '\0';
	for (line = buf; line && *line; line = nl ? nl + 1 : NULL) {
		nl = strchr(line, '\n');
		if (nl) *nl = '\0';
		if (strstr(line, "generic_pid_guard"))
			printf("KMSG %s\n", line);
	}
	fflush(stdout);
	free(buf);
}

static int run_tests(void)
{
	char backend[64];
	char msg[160];
	int rc;

	/* 1. baseline */
	check_child(10314, "com.tencent.mm", 0, "baseline");

	/* 2. load_auto */
	rc = load_ko("target_uids=99000-99999 target_comms=probe-*,canProbe* exclude_comms=nqiunativecheck backend_mode=auto");
	if (rc != 0) {
		snprintf(msg, sizeof(msg), "finit_module rc=%d", rc);
		report("load_auto", 0, msg);
		return 1;
	}
	memset(backend, 0, sizeof(backend));
	if (read_param("backend", backend, sizeof(backend)) != 0)
		strcpy(backend, "unknown");
	printf("QEMU_PG INFO backend=%s\n", backend);
	fflush(stdout);
	snprintf(msg, sizeof(msg), "backend=%s", backend);
	report("load_auto", strcmp(backend, "fp") == 0 || strcmp(backend, "kretprobe") == 0, msg);

	/* 3. normal_app */
	check_child(10314, "com.tencent.mm", 0, "normal_app");

	/* 4. uid_target */
	check_child(99012, "app_isolated", 1, "uid_target");

	/* 5. comm_target1 */
	check_child(10314, "probe-leaf", 1, "comm_target1");

	/* 6. comm_target2 */
	check_child(10314, "canProbeTest", 1, "comm_target2");

	/* 7. exclude_override */
	check_child(99012, "nqiunativecheck", 0, "exclude_override");

	/* 8. unload_restore */
	rc = unload_ko();
	if (rc != 0) {
		snprintf(msg, sizeof(msg), "delete_module rc=%d", rc);
		report("unload_restore", 0, msg);
	} else {
		check_child(99012, "app_isolated", 0, "unload_restore");
	}

	/* 9. kretprobe_mode */
	rc = load_ko("target_uids=99000-99999 target_comms=probe-*,canProbe* exclude_comms=nqiunativecheck backend_mode=kretprobe");
	if (rc != 0) {
		snprintf(msg, sizeof(msg), "finit_module kretprobe rc=%d", rc);
		report("kretprobe_mode", 0, msg);
	} else {
		int ok = 1;
		memset(backend, 0, sizeof(backend));
		if (read_param("backend", backend, sizeof(backend)) != 0 || strcmp(backend, "kretprobe") != 0) {
			ok = 0;
		}
		if (ok) {
			pid_t parent = getpid();
			pid_t pid;
			int st = 0;
			pid = fork();
			if (pid == 0) {
				if (setgid(99012) != 0 || setuid(99012) != 0) _exit(11);
				_exit(syscall(SYS_getppid) == 1 ? 0 : 1);
			}
			waitpid(pid, &st, 0);
			if (!(WIFEXITED(st) && WEXITSTATUS(st) == 0)) ok = 0;
			pid = fork();
			if (pid == 0) {
				if (prctl(PR_SET_NAME, "com.tencent.mm", 0, 0, 0) != 0) _exit(10);
				if (setgid(10314) != 0 || setuid(10314) != 0) _exit(11);
				_exit(syscall(SYS_getppid) == (long)parent ? 0 : 1);
			}
			waitpid(pid, &st, 0);
			if (!(WIFEXITED(st) && WEXITSTATUS(st) == 0)) ok = 0;
		}
		rc = unload_ko();
		if (rc != 0) ok = 0;
		snprintf(msg, sizeof(msg), "backend=%s unload_rc=%d", backend, rc);
		report("kretprobe_mode", ok, msg);
	}
	return fails;
}

int main(void)
{
	pid_t worker;
	int st = 0;
	int ok = 0;

	mount("proc", "/proc", "proc", 0, NULL);
	mount("sysfs", "/sys", "sysfs", 0, NULL);
	mount("tmpfs", "/tmp", "tmpfs", 0, NULL);
	mknod("/dev/null", S_IFCHR | 0666, makedev(1, 3));

	/* Fork a non-PID-1 parent so real getppid() != 1 during all tests. */
	worker = fork();
	if (worker == 0) {
		printf("QEMU_PG INFO worker_pid=%d\n", (int)getpid());
		fflush(stdout);
		_exit(run_tests() == 0 ? 0 : 1);
	}
	if (worker > 0 && waitpid(worker, &st, 0) == worker && WIFEXITED(st) && WEXITSTATUS(st) == 0)
		ok = 1;

	dump_pg_kmsg();
	printf("QEMU_PG FINAL %s\n", ok ? "PASS" : "FAIL");
	fflush(stdout);
	sync();
	reboot(LINUX_REBOOT_CMD_POWER_OFF);
	return ok ? 0 : 1;
}
