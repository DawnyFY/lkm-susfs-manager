#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <dirent.h>
#include <errno.h>
#include <grp.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <sys/reboot.h>
#include <sys/sysmacros.h>

#define TARGET "/tmp/looptest/secret"
#define CONTROL "/tmp/looptest/control"
#define NODE "/proc/susfs_path"

static int check(const char *name, int ok)
{
    printf("QEMU_TEST %s %s\n", ok ? "PASS" : "FAIL", name);
    return ok;
}

static int write_file(const char *path, const char *value)
{
    int fd = open(path, O_WRONLY);
    if (fd < 0) return -1;
    size_t len = strlen(value);
    ssize_t n = write(fd, value, len);
    int rc = close(fd);
    return n == (ssize_t)len && rc == 0 ? 0 : -1;
}

static int listing_has(const char *name)
{
    DIR *dir = opendir("/tmp/looptest");
    if (!dir) return -1;
    int found = 0;
    errno = 0;
    struct dirent *entry;
    while ((entry = readdir(dir)))
        if (!strcmp(entry->d_name, name)) found = 1;
    int err = errno;
    closedir(dir);
    return err ? -1 : found;
}

static int child_status(pid_t pid)
{
    int status;
    if (pid < 0) return -1;
    pid_t rc;
    do { rc = waitpid(pid, &status, 0); } while (rc < 0 && errno == EINTR);
    return rc == pid && WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

static int load_module(void)
{
    pid_t pid = fork();
    if (pid == 0) {
        execl("/loader", "/loader", "/mod.ko", "expose_proc=1", (char *)NULL);
        _exit(127);
    }
    return child_status(pid);
}

static int status_contains(const char *needle)
{
    char buf[8192];
    int fd = open(NODE, O_RDONLY);
    if (fd < 0) return 0;
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) return 0;
    buf[n] = 0;
    return strstr(buf, TARGET) && strstr(buf, needle);
}

static int app_check(void)
{
    pid_t pid = fork();
    if (pid == 0) {
        if (!check("app_uid", setgroups(0, NULL) == 0 &&
                   setgid(10123) == 0 && setuid(10123) == 0 &&
                   getuid() == 10123 && geteuid() == 10123)) _exit(1);
        if (!check("app_control", access(CONTROL, F_OK) == 0 &&
                   listing_has("control") == 1)) _exit(1);
        errno = 0;
        int rc = access(TARGET, F_OK), err = errno;
        printf("QEMU_TEST access_rc=%d errno=%d\n", rc, err);
        if (!check("app_enoent", rc == -1 && err == ENOENT)) _exit(1);
        if (!check("app_dirent_hidden", listing_has("secret") == 0)) _exit(1);
        _exit(0);
    }
    return child_status(pid) == 0;
}

#include "bl_guest.h"

int main(void)
{
    int passed = 0;
    setvbuf(stdout, NULL, _IONBF, 0);
    umask(0);
    if (!check("mounts", mount("proc", "/proc", "proc", 0, NULL) == 0 &&
               mount("sysfs", "/sys", "sysfs", 0, NULL) == 0 &&
               mount("tmpfs", "/dev", "tmpfs", 0, "mode=0755") == 0 &&
               mknod("/dev/kmsg", S_IFCHR | 0600, makedev(1, 11)) == 0 &&
               mount("tmpfs", "/tmp", "tmpfs", 0, "mode=1777") == 0)) goto done;
    int rc = load_module();
    printf("QEMU_TEST loader_rc=%d\n", rc);
    if (!check("loader", rc == 0)) goto done;
    if (!check("module", access("/sys/module/susfs_guard_lkm", F_OK) == 0)) goto done;
    if (!check("node", access(NODE, F_OK) == 0)) goto done;
    if (!check("fixtures", mkdir("/tmp/looptest", 0777) == 0 &&
               mkdir(CONTROL, 0777) == 0)) goto done;
    errno = 0;
    rc = access(TARGET, F_OK);
    if (!check("initial_absent", rc == -1 && errno == ENOENT)) goto done;
    if (!check("add_loop", write_file(NODE, "add_loop " TARGET "\n") == 0)) goto done;
    if (!check("pending", status_contains("(pending: no inode yet)"))) goto done;
    if (!check("create_target", mkdir(TARGET, 0777) == 0)) goto done;
    int resolved = 0;
    for (int i = 0; i < 150; i++) {
        if (status_contains("dirent: pending=0") && !status_contains("(pending: no inode yet)")) {
            resolved = 1;
            break;
        }
        usleep(100000);
    }
    if (!check("resolved", resolved)) goto done;
    if (!check("root_visible", access(TARGET, F_OK) == 0 && listing_has("secret") == 1)) goto done;
    if (!check("app_child", app_check())) goto done;
    if (!bl_tests()) goto done;
    passed = 1;
done:
    printf("QEMU_TEST RESULT=%s\n", passed ? "PASS" : "FAIL");
    sync();
    reboot(RB_POWER_OFF);
    for (;;) pause();
}
