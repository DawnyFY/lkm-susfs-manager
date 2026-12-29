#ifndef SUSFS_PROC_VIEW_H
#define SUSFS_PROC_VIEW_H
#include <linux/types.h>
int susfs_proc_view_init(void);
void susfs_proc_view_exit(void);
void susfs_proc_view_sync_uname(const char *rel, const char *ver, bool enable);
#endif
