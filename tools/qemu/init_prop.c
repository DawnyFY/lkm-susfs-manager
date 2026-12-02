/* 复现用 init：造一个假的 /dev/__properties__ 区域文件，让 spoof_prop 真正走页改写。
 * 目的是在 QEMU 串口日志里拿到崩溃栈，而不是在真机上反复复位。 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <sys/reboot.h>
#include <sys/sysmacros.h>

#define PROP_VALUE_MAX 92

static void say(const char *s) { printf("QEMU_TEST %s\n", s); fflush(stdout); }

static int mkdir_p(const char *p)
{
    char tmp[256];
    snprintf(tmp, sizeof(tmp), "%s", p);
    for (char *q = tmp + 1; *q; q++) {
        if (*q == '/') { *q = 0; mkdir(tmp, 0755); *q = '/'; }
    }
    return mkdir(tmp, 0755);
}

static int write_file(const char *path, const void *data, size_t len)
{
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return -1;
    ssize_t n = write(fd, data, len);
    close(fd);
    return n == (ssize_t)len ? 0 : -1;
}

static const char *names[] = {
    "ro.boot.verifiedbootstate",
    "ro.boot.flash.locked",
    "ro.boot.vbmeta.device_state",
};

static int build_area(const char *path)
{
    static unsigned char buf[4096 * 2];
    size_t off = 0;
    memset(buf, 0, sizeof(buf));
    for (unsigned i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        memset(buf + off, 0, PROP_VALUE_MAX);
        memcpy(buf + off, "old", 3);   /* 值槽必须以 NUL 结尾，否则 prop_record_ok 会拒绝 */
        off += PROP_VALUE_MAX;
        size_t n = strlen(names[i]);
        memcpy(buf + off, names[i], n);
        off += n + 1;
        off = (off + 7) & ~(size_t)7;
    }
    while (off < sizeof(buf)) buf[off++] = 0;
    return write_file(path, buf, sizeof(buf));
}

int main(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    umask(0);
    mkdir("/proc", 0755); mkdir("/sys", 0755); mkdir("/dev", 0755); mkdir("/data", 0755);
    mount("proc", "/proc", "proc", 0, NULL);
    mount("sysfs", "/sys", "sysfs", 0, NULL);
    mount("tmpfs", "/dev", "tmpfs", 0, "mode=0755");
    mount("tmpfs", "/data", "tmpfs", 0, "mode=0755");
    mknod("/dev/kmsg", S_IFCHR | 0600, makedev(1, 11));
    say("mounts ok");

    mkdir_p("/dev/__properties__");
    if (build_area("/dev/__properties__/u:object_r:bootloader_prop:s0") != 0) {
        say("area build FAILED");
        goto out;
    }
    say("area built");

    mkdir_p("/data/adb/susfs_allinone/config");
    const char *cfg = "ro.boot.verifiedbootstate = green\nro.boot.flash.locked = 1\n";
    if (write_file("/data/adb/susfs_allinone/config/prop_spoof.conf", cfg, strlen(cfg)) != 0)
        say("cfg write FAILED");

    pid_t pid = fork();
    if (pid == 0) {
        execl("/loader", "/loader", "/mod.ko", "expose_proc=1", (char *)NULL);
        _exit(127);
    }
    int st = 0;
    waitpid(pid, &st, 0);
    printf("QEMU_TEST load_rc=%d\n", WIFEXITED(st) ? WEXITSTATUS(st) : -1);

    const char *base = "/sys/module/susfs_guard_lkm/parameters/";
    char p[256];
    snprintf(p, sizeof(p), "%sprop_spoof_stage", base);
    write_file(p, "4\n", 2);
    say("stage=4 set");

    snprintf(p, sizeof(p), "%sprop_spoof", base);
    say("about to trigger prop_spoof");
    int fd = open(p, O_WRONLY);
    if (fd < 0) { printf("QEMU_TEST open prop_spoof errno=%d\n", errno); goto out; }
    ssize_t n = write(fd, "1\n", 2);
    close(fd);
    printf("QEMU_TEST trigger write=%zd errno=%d\n", n, errno);
    say("trigger returned without crash");
out:
    sync();
    reboot(RB_POWER_OFF);
    return 0;
}
