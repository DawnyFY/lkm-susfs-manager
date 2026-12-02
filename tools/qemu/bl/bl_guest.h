#include <sys/syscall.h>

#define BL_PARAM "/sys/module/susfs_guard_lkm/parameters/kernel_bl_hide"
#define BL_STATUS "/sys/module/susfs_guard_lkm/parameters/kernel_bl_hide_status"
static int bl_read(const char *path, char *out, size_t size)
{
    int fd = open(path, O_RDONLY);
    ssize_t n;
    if (fd < 0) return 0;
    n = read(fd, out, size - 1);
    close(fd);
    if (n < 0 || n == (ssize_t)size - 1) return 0;
    out[n] = 0;
    return 1;
}
static int bl_write(const char *value)
{
    int fd = open(BL_PARAM, O_WRONLY);
    ssize_t n;
    if (fd < 0) return 0;
    n = write(fd, value, strlen(value));
    if (n != (ssize_t)strlen(value)) printf("QEMU_TEST bl_write_errno=%d\n", errno);
    close(fd);
    return n == (ssize_t)strlen(value);
}
/* The device-tree view: /proc/device-tree is a symlink into /sys/firmware/devicetree, and a
 * property is served through memory_read_from_buffer.  QEMU's virt machine puts the -append
 * string into /chosen/bootargs, so the androidboot keys are there to be rewritten. */
static int bl_dt_view(int locked)
{
    char dt[8192];
    if (!bl_read("/proc/device-tree/chosen/bootargs", dt, sizeof(dt))) return 0;
    if (locked)
        return strstr(dt, "androidboot.verifiedbootstate=green") &&
               strstr(dt, "androidboot.flash.locked=1") &&
               strstr(dt, "androidboot.vbmeta.device_state=locked");
    return strstr(dt, "androidboot.verifiedbootstate=orange") &&
           strstr(dt, "androidboot.flash.locked=0");
}
static int bl_view(int locked)
{
    char cmd[8192], boot[8192];
    if (!bl_read("/proc/cmdline", cmd, sizeof(cmd)) ||
        !bl_read("/proc/bootconfig", boot, sizeof(boot))) return 0;
    if (!strstr(cmd, "bl_fixture.keep=unchanged") ||
        !strstr(boot, "bl_fixture.keep = \"unchanged\"")) return 0;
    if (locked)
        return strstr(cmd, "androidboot.device_state=locked") &&
            strstr(boot, "androidboot.device_state = \"locked\"") &&
            strstr(cmd, "androidboot.flash.locked=1") &&
            strstr(cmd, "androidboot.verifiedbootstate=green") &&
            strstr(cmd, "androidboot.vbmeta.device_state=locked") &&
            strstr(boot, "androidboot.flash.locked = \"1\"") &&
            strstr(boot, "androidboot.verifiedbootstate = \"green\"") &&
            strstr(boot, "androidboot.vbmeta.device_state = \"locked\"") &&
            !strstr(cmd, "orange") && !strstr(boot, "orange");
    return strstr(cmd, "androidboot.device_state=unlocked") &&
        strstr(boot, "androidboot.device_state = \"unlocked\"") &&
        strstr(cmd, "androidboot.vbmeta.device_state=unlocked") &&
        strstr(boot, "androidboot.verifiedbootstate = \"orange\"") &&
        strstr(cmd, "androidboot.flash.locked=0") &&
        strstr(cmd, "androidboot.verifiedbootstate=orange") &&
        strstr(boot, "androidboot.flash.locked = \"0\"") &&
        strstr(boot, "androidboot.vbmeta.device_state = \"unlocked\"");
}
static int bl_concurrent(void)
{
    pid_t readers[4];
    int ok = 1;
    for (int i = 0; i < 4; i++) {
        readers[i] = fork();
        if (readers[i] == 0) {
            for (int j = 0; j < 100; j++) if (!bl_view(1)) _exit(1);
            _exit(0);
        }
        if (readers[i] < 0) ok = 0;
    }
    for (int i = 0; i < 4; i++)
        if (readers[i] > 0 && child_status(readers[i]) != 0) ok = 0;
    return ok;
}
static int bl_tests(void)
{
    char cmd[8192], boot[8192], now[8192], status[256];
    pid_t pid;
    int wstatus;
    if (!check("bl_original", bl_view(0) && bl_read("/proc/cmdline", cmd, sizeof(cmd)) &&
               bl_read("/proc/bootconfig", boot, sizeof(boot)))) return 0;
    if (!check("bl_default_off", bl_read(BL_PARAM, now, sizeof(now)) && !strcmp(now,"0\n"))) return 0;
    if (!check("bl_enable", bl_write("1\n"))) return 0;
    if (!check("bl_global_root", bl_view(1))) return 0;
    if (!check("bl_devicetree", bl_dt_view(1))) return 0;
    pid = fork();
    if (pid == 0) {
        int ok = setgroups(0, NULL) == 0 && setgid(10123) == 0 && setuid(10123) == 0;
        ok = check("bl_app_view", ok && bl_view(1));
        ok = check("bl_app_write_denied", !bl_write("0\n")) && ok;
        _exit(ok ? 0 : 1);
    }
    if (!check("bl_app_child", pid > 0 && waitpid(pid, &wstatus, 0) == pid &&
               WIFEXITED(wstatus) && WEXITSTATUS(wstatus) == 0)) return 0;
    if (!check("bl_invalid_rejected", !bl_write("invalid") && bl_view(1))) return 0;
    int repeated = 1;
    for (int i = 0; i < 100; i++) if (!bl_view(1)) repeated = 0;
    if (!check("bl_repeated", repeated)) return 0;
    if (!check("bl_concurrent", bl_concurrent())) return 0;
    int cycles = 1;
    for (int i = 0; i < 8 && cycles; i++) {
        cycles = bl_write("0\n") && bl_view(0) &&
            bl_read("/proc/cmdline", now, sizeof(now)) && !strcmp(cmd, now) &&
            bl_read("/proc/bootconfig", now, sizeof(now)) && !strcmp(boot, now) &&
            bl_write("1\n") && bl_view(1);
    }
    if (!check("bl_toggle_cycles", cycles)) return 0;
    if (!check("bl_unknown_preserved", bl_read("/proc/cmdline", now, sizeof(now)) &&
               strstr(now, "bl_fixture.keep=unchanged") &&
               bl_read("/proc/bootconfig", now, sizeof(now)) &&
               strstr(now, "bl_fixture.keep = \"unchanged\""))) return 0;
    if (!check("bl_status", bl_read(BL_STATUS,status,sizeof(status)) &&
               strstr(status,"enabled=1 cmdline=1 bootconfig=1") &&
               strstr(status,"missed_cmdline=0") && strstr(status,"missed_bootconfig=0"))) return 0;
    if (!check("bl_disable", bl_write("0\n"))) return 0;
    if (!check("bl_restore", bl_read("/proc/cmdline", now, sizeof(now)) && !strcmp(cmd,now) &&
               bl_read("/proc/bootconfig", now, sizeof(now)) && !strcmp(boot,now))) return 0;
    if (!check("bl_devicetree_restore", bl_dt_view(0))) return 0;
    if (!check("bl_reenable", bl_write("1\n") && bl_view(1))) return 0;
    if (!check("bl_unload", syscall(SYS_delete_module,"susfs_guard_lkm",O_NONBLOCK) == 0)) return 0;
    if (!check("bl_unload_restore", bl_read("/proc/cmdline", now, sizeof(now)) && !strcmp(cmd,now) &&
               bl_read("/proc/bootconfig", now, sizeof(now)) && !strcmp(boot,now))) return 0;
    return 1;
}
