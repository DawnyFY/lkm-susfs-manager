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
/* proc_view 层（/proc 视图重写）的断言用路径与目标值 */
#define PV_PARAM   "/sys/module/susfs_guard_lkm/parameters/proc_view"
#define PV_STATUS  "/sys/module/susfs_guard_lkm/parameters/proc_view_status"
#define PV_RELEASE "/sys/module/susfs_guard_lkm/parameters/proc_view_release"
#define PV_VERSION "/sys/module/susfs_guard_lkm/parameters/proc_view_version"
#define PV_FAKE_REL "5.99.0-android99-8-gdeadbeef"
#define PV_FAKE_VER "#1 SMP PREEMPT Wed Jan  1 00:00:00 UTC 2025"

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

/* 读整个文本文件（断言用；失败返回 0） */
static int read_text(const char *path, char *buf, size_t cap)
{
    int fd = open(path, O_RDONLY);
    ssize_t n;
    if (fd < 0) return 0;
    n = read(fd, buf, cap - 1);
    close(fd);
    if (n <= 0) return 0;
    buf[n] = 0;
    /* 去掉结尾换行，便于整行比较 */
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r')) buf[--n] = 0;
    return 1;
}

/* 取 /proc/version 里的 release 段：第三个空格分隔 token（"Linux version <rel> ...") */
static const char *version_release(const char *line)
{
    static char out[128];
    const char *p = line;
    int field = 0;
    size_t n = 0;
    while (*p && field < 2) {
        while (*p && *p != ' ') p++;
        while (*p == ' ') p++;
        field++;
    }
    while (*p && *p != ' ' && n < sizeof(out) - 1) out[n++] = *p++;
    out[n] = 0;
    return out;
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
    /* ---- proc_view 独立断言 ----
     * 断言口径：开启前后 /proc/version 与 /proc/sys/kernel/osrelease 的内容必须与参数一致；
     * 关闭后必须回到内核真值。只看这两个文件，不依赖 uname(2)（那是 SUSFS uname 层的事）。 */
    if (!check("pv_param", access(PV_PARAM, F_OK) == 0)) goto done;
    if (!check("pv_status", access(PV_STATUS, F_OK) == 0)) goto done;
    {
        char before_ver[512], before_rel[128], before_sys_ver[256], after_ver[512], after_rel[128], after_sys_ver[256], restored[512], restored_sys_ver[256];
        if (!read_text("/proc/version", before_ver, sizeof(before_ver))) {
            check("pv_read_before", 0); goto done;
        }
        if (!read_text("/proc/sys/kernel/osrelease", before_rel, sizeof(before_rel))) {
            check("pv_read_osrelease", 0); goto done;
        }
        if (!read_text("/proc/sys/kernel/version", before_sys_ver, sizeof(before_sys_ver))) {
            check("pv_read_sys_version", 0); goto done;
        }
        if (!check("pv_write_target",
                   write_file(PV_RELEASE, PV_FAKE_REL "\n") == 0 &&
                   write_file(PV_VERSION, PV_FAKE_VER "\n") == 0)) goto done;
        if (!check("pv_enable", write_file(PV_PARAM, "1\n") == 0)) goto done;

        if (!read_text("/proc/version", after_ver, sizeof(after_ver))) {
            check("pv_read_after", 0); goto done;
        }
        if (!read_text("/proc/sys/kernel/osrelease", after_rel, sizeof(after_rel))) {
            check("pv_read_after_osrelease", 0); goto done;
        }
        if (!read_text("/proc/sys/kernel/version", after_sys_ver, sizeof(after_sys_ver))) {
            check("pv_read_after_sys_version", 0); goto done;
        }
        /* 1) 伪装值必须出现在 /proc/version 里，且原来的真 release 不再出现 */
        if (!check("pv_version_spoofed", strstr(after_ver, PV_FAKE_REL) != NULL)) goto done;
        if (!check("pv_version_real_gone", strstr(after_ver, version_release(before_ver)) == NULL)) goto done;
        if (!check("pv_version_ver_spoofed", strstr(after_ver, PV_FAKE_VER) != NULL)) goto done;
        /* 尾部（编译器信息 / 构建时间）必须原样保留：只换 release 与 version，不能把整行截断 */
        if (!check("pv_version_tail_kept", strstr(after_ver, "clang") != NULL &&
                                          strlen(after_ver) > strlen(PV_FAKE_REL) + 20)) goto done;
        /* 2) osrelease 与 sys/kernel/version 必须整行等于伪装值 */
        if (!check("pv_osrelease_spoofed",
                   strncmp(after_rel, PV_FAKE_REL, strlen(PV_FAKE_REL)) == 0)) goto done;
        if (!check("pv_sys_version_spoofed",
                   strcmp(after_sys_ver, PV_FAKE_VER) == 0)) goto done;
        /* 形状必须与真内核一致：以换行结尾、字节里没有 NUL —— 否则本身就是特征 */
        {
            unsigned char raw[256];
            ssize_t rd;
            int fd = open("/proc/sys/kernel/osrelease", O_RDONLY);
            memset(raw, 0, sizeof(raw));
            rd = fd >= 0 ? read(fd, raw, sizeof(raw)) : -1;
            if (fd >= 0) close(fd);
            if (!check("pv_osrelease_lineshape",
                       rd > 1 && raw[rd - 1] == '\n' && memchr(raw, 0, (size_t)rd) == NULL)) goto done;
            fd = open("/proc/sys/kernel/version", O_RDONLY);
            memset(raw, 0, sizeof(raw));
            rd = fd >= 0 ? read(fd, raw, sizeof(raw)) : -1;
            if (fd >= 0) close(fd);
            if (!check("pv_sys_version_lineshape",
                       rd > 1 && raw[rd - 1] == '\n' && memchr(raw, 0, (size_t)rd) == NULL)) goto done;
        }
        /* 3) 关闭后必须回到内核真值（说明没有污染全局 utsname） */
        if (!check("pv_disable", write_file(PV_PARAM, "0\n") == 0)) goto done;
        if (!read_text("/proc/version", restored, sizeof(restored))) {
            check("pv_read_restored", 0); goto done;
        }
        if (!read_text("/proc/sys/kernel/version", restored_sys_ver, sizeof(restored_sys_ver))) {
            check("pv_read_restored_sys_version", 0); goto done;
        }
        if (!check("pv_restored", strcmp(restored, before_ver) == 0)) goto done;
        if (!check("pv_sys_version_restored", strcmp(restored_sys_ver, before_sys_ver) == 0)) goto done;
    }
    passed = 1;
done:
    printf("QEMU_TEST RESULT=%s\n", passed ? "PASS" : "FAIL");
    sync();
    reboot(RB_POWER_OFF);
    for (;;) pause();
}
