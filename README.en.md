<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/banner-light.svg">
    <img alt="LKM SUSFS Manager" src="docs/assets/banner-dark.svg" width="760">
  </picture>
</p>

<p align="center">
  <a href="README.md">中文</a> · English<br>
  <b>Multi-manager SUSFS LKM auto-matching, loading, hiding rules &amp; WebUI manager</b>
</p>

<p align="center">
  <img alt="License" src="https://img.shields.io/badge/license-GPL--3.0-blue.svg">
  <img alt="LKM" src="https://img.shields.io/badge/LKM-GPL--2.0-teal.svg">
  <img alt="Component" src="https://img.shields.io/badge/component-AGPL--3.0-orange.svg">
  <img alt="Arch" src="https://img.shields.io/badge/arch-arm64-lightgrey.svg">
  <img alt="KMI" src="https://img.shields.io/badge/KMI-8%20targets-green.svg">
  <img alt="Managers" src="https://img.shields.io/badge/managers-KernelSU%20%7C%20Magisk%20%7C%20APatch-blueviolet.svg">
  <img alt="Release" src="https://img.shields.io/github/v/release/DawnyFY/lkm-susfs-manager?color=brightgreen">
</p>

---

A **multi-manager** SUSFS LKM manager: auto-detect KMI → load the SUSFS LKM → apply rules → write status back to the module description. Includes a MIUIX-style WebUI (Chinese/English).

Since 1.2.7 it also ships a **self-developed kernel module**, Probe PID Guard (`generic_pid_guard`, GPL-2.0, source at `source/generic_pid_guard/`), using a `sys_call_table` FP Hook (auto-falling back to `kretprobe` when incompatible) with all 8 exact KMIs bundled to spoof `getppid` for matching UID/comm targets.

**Since 1.3.3** it additionally ships a **forked SUSFS LKM maintained by this project** (based on upstream `v2.4.0-r9`, all 8 KMIs, source under `source/upstream-lkm/`) with kernel-side **bootloader-view hiding** (`kernel_bl_hide`), **property-area rewriting** (`spoof_prop`), **kernel version view syncing** (`proc_view`, synced automatically with `spoof_uname`), and **LSPosed v2.x held-FD compatibility bypass** (`held_fd_bypass`). The upstream official LKM stays the default; enable "prefer fork LKM" in the config page to switch.

It is no longer limited to the KernelSU family:

- **KernelSU family**: official KernelSU / SukiSU / ReSukiSU / BakaSU / KernelSU Next
- **Magisk**: rules are applied in the late_start stage
- **APatch / KernelPatch**: experimental; the LKM is not loaded by default and must be explicitly allowed

> **Experimental project.** KSU family has real-device cold/hot boot validation; Magisk has code-level support only; APatch has **basic on-device verification** on a Xiaomi 11 Ultra (`apd module install`, manager detection, integrity 57/57, safe skip when no SUSFS backend). Rule apply needs a SUSFS backend; boot-stage flow and multi-device differences are not accepted. Flashing and rooting are risky; keep a recovery path.

## Compatibility

| Manager | Support | Validation | Boot stages |
|---|---|---|---|
| KernelSU official / SukiSU / ReSukiSU / BakaSU / KernelSU Next | Full | SukiSU cold/hot boot tested; others code-compatible, not device-tested individually | post-fs-data → boot-completed |
| Magisk | Full | Code-level support; no real-device cold boot test | post-fs-data → service |
| APatch / KernelPatch | **Experimental** | Xiaomi 11 Ultra **basic verification**: `apd module install` + manager detection + integrity 57/57 + safe `skipped` without a backend; rule apply / boot-stage flow not accepted; plus QEMU GKI | post-fs-data → boot-completed, LKM denied by default |

## Quick start

1. Download `susfs_allinone-<version>.zip` from [Releases](https://github.com/DawnyFY/lkm-susfs-manager/releases).
2. Install with your manager:
   - **KernelSU family**: Modules → Install from local storage.
   - **Magisk**: Modules → Install from local storage.
   - **APatch**: install the zip using an APatch-compatible module method (basic install verified on a Xiaomi 11 Ultra; the full Manager flow and boot stages are not yet accepted). The LKM stays disabled by default.
3. Reboot, or run the module Action to load manually.
4. Open the WebUI to inspect status and rules.

Upgrade by flashing the new zip over the old one; `config/` and `state/` are preserved.

## Features

- **8 KMI targets** (android12-5.10 through android17-6.18). Shared 5.15 kernels without an Android tag use SDK-based disambiguation where possible.
- **Manager-aware boot stages**: KSU family / APatch use `boot-completed`; Magisk uses `service`. Late-load temporary-root setups get a fallback.
- **APatch / KernelPatch detection**: recognizes `/data/adb/ap` / `apd`; disables overlapping `avc_spoof`; denies LKM loading by default.
- **KernelPatch runtime probe**: reads the `KernelPatch Version:` dmesg banner; reports `unknown` when dmesg is unavailable instead of guessing.
- **Boot guard / pstore crash pause / half-load protection**: avoids bootloops after a bad LKM.
- **Rules and hiding**: `sus_path`, `sus_mount`, `try_umount`, `hide_modules`, AVC spoofing, optional extra hiding.
- **WebUI**: status / config / PID hiding / logs / about; APatch environments get an extra APatch card.
- **Three themes & independent nav bar** (1.2.8+ / 1.3.5+): cool blue with rounded cards (default), warm gray minimal, and limited-edition New Year red-gold (1.3.5+, hidden by default, unlocked Dec 31 – Jan 3 with a one-time opt-in switch popup; previewable anytime via `?theme=newyear`); navigation bar position (`bottom` / `top`) is configured independently without jumping on theme switches; switch on the About page, remembered locally.
- **App hiding & full-screen picker** (1.3.4+): `hidden_apps`, `priority_uid_filter`, and a three-stage progressive `AppPicker` (search, selected pinned to top, batched WebP icon loading).
- **Faster saving & log viewer overhaul** (1.3.4+ / 1.3.5+): single-round-trip `save_apply` with no-change fast path; log tab with `load`/`apply`/`crash`/`stats` tabs, warning/error filters, keyword search, and NUL-free export.
- **Probe PID Guard (Beta, optional)**: self-developed `generic_pid_guard` LKM using a `sys_call_table` FP Hook (O(1) fast reject, auto-fallback to `kretprobe`, selectable `auto`/`fp`/`kretprobe`) to spoof `getppid` for matching UID ranges / comm prefixes; all **8 exact KMIs** bundled with a cross-boot crash guard; disabled by default since 1.2.8; enable it on the PID hiding page; after loading it registers itself in `/proc/susfs_hide_modules` alongside `kernelsu`.
- **First-class "PID hiding" page**: status cards (enabled / kernel module / visible in kernel / hide list / last result / hook backend / matched processes) plus hook mode selector and independent save; parameter changes reload the module, disabling unloads it.
- **Fork LKM (1.3.3+, optional)**: based on upstream `v2.4.0-r9`, all 8 KMIs bundled; includes `kernel_bl_hide`, `spoof_prop`, `proc_view` (auto-syncing `/proc/version`, `/proc/sys/kernel/osrelease`, and `/proc/sys/kernel/version` with `spoof_uname`), and `held_fd_bypass` for LSPosed v2.x compatibility (only allows regular files where the caller already holds an open FD and the target is not explicitly hidden, keeping `/data/adb` path probes returning `-ENOENT`).

## APatch (experimental)

Under APatch/KernelPatch the SUSFS LKM is **not auto-loaded** and manual loading is denied. If your kernel has no built-in SUSFS and you accept the risk:

```sh
su -c "sh /data/adb/modules/susfs_allinone/ctl.sh allow_lkm"
```

Or use the APatch card in the WebUI. A QEMU module-level path has passed 14/14 assertions, but real-device install, ABI, and WebUI interaction are not verified.

Read [APatch experimental support](docs/APATCH.md) (Chinese) before enabling it.

## Self-developed kernel module (1.2.7+)

The module carries two kernel-side components with different origins:

| Component | Origin | License | Notes |
|---|---|---|---|
| `lib/susfs_guard_lkm-*.ko`, `bin/susfs_insmod` | upstream inforcqb/susfs4ksu-lkm | GPL-2.0 | unmodified; sha256 matches the upstream release |
| `lib/pid_guard/<kmi>/generic_pid_guard.ko` | **developed in this project** | GPL-2.0 | source ships in the repository: `source/generic_pid_guard/` |
| `lib/fork/susfs_guard_lkm-*.ko` | **project-maintained fork** (upstream `v2.4.0-r9` + project patches) | GPL-2.0 | source & patches: `source/upstream-lkm/`; disabled by default (`use_fork_lkm=0`) |

Probe PID Guard is written and built here: by default it uses a `sys_call_table` FP Hook (O(1) fast reject, auto-falling back to `kretprobe __arm64_sys_getppid` when incompatible) to rewrite the return value for matched targets. All **8 exact KMIs** are bundled with a cross-boot crash guard (`pid_guard.loading` / `pid_guard.paused`).
Parameters are passed at insmod time (`target_uids` / `target_comms` / `exclude_comms` / `backend_mode=auto|fp|kretprobe`) and the sysfs
parameters are `0440` (root only). It is optional and **disabled by default since 1.2.8**; on upgrade, a config that
is still the 1.2.7 factory default is migrated to disabled, while modified configs are left untouched.

## Safety

- Do not load the LKM twice; do not enable two SUSFS LKM modules at the same time.
- Do not run `rmmod susfs_guard_lkm`; disable the module and reboot instead.
- APatch opt-in may cause a bootloop; test devices only.
- Keep `load.log` and `apply.log` when reporting issues.

Full safety and disclaimer: [SAFETY.md](docs/SAFETY.md) (Chinese).

## Verification and limitations

- KSU family cold boot on-device (1.3.5, Xiaomi 15 Ultra / `android15-6.6`): fork LKM (`v2.4.0-r9` base) loads with `resolved 147/147`,
  `integrity=ok`, `apply rc=0`, 23 rules active, `pid_guard` FP Hook loaded and hidden, `kernel_bl_hide` and `prop_spoof` enabled.
- QEMU GKI: 16/16 guest assertions across all 8 KMIs (`docs/qemu-matrix-134/`); PID Guard 6.1/6.6/6.12/6.18 pass under PAC+BTI (`tools/qemu/pid_guard/`); module-level APatch path 14/14.
- Offline & CI: Shell tests **87/87 PASS**, Python tests **20/20 OK**, C host tests **2/2 PASS**, WebUI Vitest **22 files / 195 tests PASS**, release gates **10/10 OK**.
- Not verified: Magisk real-device cold boot, APatch real-device full chain, the other 7 KMI targets on real hardware.
- PID Guard: only 6.6.77 verified on real hardware (load / hide / live reload / unload); the other 7 KMIs are not device-tested yet (6.1/6.6/6.12/6.18 verified in QEMU with PAC+BTI).
- `sus_path` directory recreation: since 1.2.7 regular rules are also compared by inode, so the next apply drops the stale rule and re-adds the new inode; instant recovery would still need a kernel event hook (prototype not merged).
- Default hiding of `/data/adb`: NeoZygisk users must remove that line; the module/SUSFS cannot exclude a subdirectory from a hidden parent (externally reported zygote loop risk).

See [VERIFICATION.md](docs/VERIFICATION.md) (Chinese).

## Documentation

Detailed documentation is currently in Chinese. The English README covers the quick start; the following pages contain the full details.

| Document | Content |
|---|---|
| [INSTALL.md](docs/INSTALL.md) | KSU / Magisk / APatch install, upgrade, rollback |
| [APATCH.md](docs/APATCH.md) | APatch verified/unverified scope, opt-in, risks |
| [KMI.md](docs/KMI.md) | KMI table, dirty kernels, force KMI, diagnostics |
| [CONFIG.md](docs/CONFIG.md) | config.ini, rule files, WebUI |
| [FAQ.md](docs/FAQ.md) | load failures, APatch card, Magisk, Zygisk |
| [VERIFICATION.md](docs/VERIFICATION.md) | device/QEMU/offline results, limitations |
| [SAFETY.md](docs/SAFETY.md) | safety rules and disclaimer |
| [UPSTREAM.md](docs/UPSTREAM.md) | upstream components, versions, licenses, credits |
| [SUPPORT.md](docs/SUPPORT.md) | feedback channels and required information |

## Feedback

- Bugs: [open an issue](https://github.com/DawnyFY/lkm-susfs-manager/issues/new?template=bug_report.yml)
- Feature requests: [feature request](https://github.com/DawnyFY/lkm-susfs-manager/issues/new?template=feature_request.yml)
- Usage / configs: [Discussions](https://github.com/DawnyFY/lkm-susfs-manager/discussions)
- Security: see `SECURITY.md`; do not open a public issue
- Upstream `.ko` / `ksu_susfs` issues: report to the upstream projects

Please include `load.log`, `apply.log` and `ctl.sh status`. For APatch, also include the KernelPatch version and `allow_lkm` state.

## License (layered since 1.3.1)

This release uses a **layered license** model; each component stays under its own license as an aggregate distribution:

| Component | License | Text |
|---|---|---|
| Project-owned code: scripts / installer / WebUI / tools | **GPL-3.0-only** | `LICENSE` |
| Self-developed kernel module `generic_pid_guard.ko` | GPL-2.0-only (kernel compatibility) | `LICENSE-GPL-2.0` |
| Upstream / fork kernel modules `susfs_guard_lkm-*.ko`, `bin/susfs_insmod` | GPL-2.0 (inforcqb / simonpunk) | `LICENSE-GPL-2.0` |
| Upstream userspace binary `bin/ksu_susfs_good` | AGPL-3.0 (sidex15) | `LICENSE-AGPL-3.0` |

Kernel modules are derivative works of the Linux kernel (`GPL-2.0-only`), which is incompatible with GPLv3, so `.ko` artifacts are never relicensed under GPLv3. Copyright and licenses remain with the original authors; see [UPSTREAM.md](docs/UPSTREAM.md), `NOTICE`, and `provenance.json`.

---

**If you do not fully understand the risks, do not install this module.**
