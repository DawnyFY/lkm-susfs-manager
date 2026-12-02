// SPDX-License-Identifier: GPL-2.0
#ifndef SUSFS_SPOOF_PROP_H
#define SUSFS_SPOOF_PROP_H

/* Property-area rewriting: the boot surface that ordinary proc hooks cannot reach.
 *
 * /proc/cmdline and /proc/bootconfig are generated on every read, so a kretprobe can rewrite
 * them.  Properties are different: bionic reads /dev/__properties__/<context> directly through
 * mmap, so the value a reader sees lives in the page cache of that file.  Rewriting there keeps
 * one consistent copy for every reader - system_server, zygote, an app - without a resetprop
 * process, without touching the property trie, and without bumping the serial, which is the
 * counter a detector compares against the "never written" baseline of the system image.
 */
int susfs_spoof_prop_init(void);
void susfs_spoof_prop_exit(void);

#endif
