# LKM SUSFS Manager

<p align="center">
  <b>KernelSU family · Magisk · APatch (experimental)</b><br>
  <b>SUSFS LKM auto-match / load / rule manager</b><br>
  <sub><a href="README.md">中文</a> · English</sub>
</p>

<p align="center">
  <img alt="License" src="https://img.shields.io/badge/license-GPL--2.0-blue.svg">
  <img alt="Component" src="https://img.shields.io/badge/component-AGPL--3.0-orange.svg">
  <img alt="Arch" src="https://img.shields.io/badge/arch-arm64-lightgrey.svg">
  <img alt="KMI" src="https://img.shields.io/badge/KMI-8%20targets-green.svg">
  <img alt="Managers" src="https://img.shields.io/badge/managers-KernelSU%20%7C%20Magisk%20%7C%20APatch-blueviolet.svg">
  <img alt="Release" src="https://img.shields.io/github/v/release/DawnyFY/lkm-susfs-manager?color=brightgreen">
</p>

---

A **multi-manager** SUSFS LKM manager: auto-detect KMI → load the SUSFS LKM → apply rules → write status back to the module description. Includes a MIUIX-style WebUI (Chinese/English).

Since 1.2.7 it also ships a **self-developed kernel module**, Probe PID Guard (`generic_pid_guard`, GPL-2.0, source at `source/generic_pid_guard/`), which spoofs `getppid` for matching UID/comm targets.

**Since 1.3.3** it additionally ships a **forked SUSFS LKM maintained by this project** (all 8 KMIs, source under `source/upstream-lkm/`) with kernel-side **bootloader-view hiding** (`kernel_bl_hide`) and **property-area rewriting** (`spoof_prop`). The upstream official LKM stays the default; enable "prefer fork LKM" in the config page to switch.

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
- **Two themes** (1.2.8+): cool blue with rounded cards (default) and warm gray minimal; switch on the About page, remembered locally.
- **Probe PID Guard (Beta, optional)**: self-developed `generic_pid_guard` LKM using `kretprobe __arm64_sys_getppid` to spoof `getppid` for matching UID ranges / comm prefixes; six KMIs bundled (5.10/5.15/6.1/6.6/6.12/6.18); disabled by default since 1.2.8; enable it on the PID hiding page; after loading it registers itself in `/proc/susfs_hide_modules` alongside `kernelsu`.
- **First-class "PID hiding" page**: six status cards (enabled / kernel module / visible in kernel / hide list / last result / matched processes) plus independent save; parameter changes reload the module, disabling unloads it.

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

Probe PID Guard is written and built here: `kretprobe __arm64_sys_getppid`, rewriting the return value for matched
targets; parameters are passed at insmod time (`target_uids` / `target_comms` / `exclude_comms`) and the sysfs
parameters are `0440` (root only). It is optional and **disabled by default since 1.2.8**; on upgrade, a config that
is still the 1.2.7 factory default is migrated to disabled, while modified configs are left untouched.

## Safety

- Do not load the LKM twice; do not enable two SUSFS LKM modules at the same time.
- Do not run `rmmod susfs_guard_lkm`; disable the module and reboot instead.
- APatch opt-in may cause a bootloop; test devices only.
- Keep `load.log` and `apply.log` when reporting issues.

Full safety and disclaimer: [SAFETY.md](docs/SAFETY.md) (Chinese).

## Verification and limitations

- KSU family on-device (1.3.3, Xiaomi 15 Ultra / 6.6.77): fork LKM loads with `resolved 126/126`, 36 parameters,
  `integrity=ok`, `apply rc=0`, 16 rules active.
- Offline: **73 passed / 0 failed / 3 skipped** (skips need node or a specific environment), WebUI **19 files / 171 tests**, gates **7/7**.
- QEMU GKI: LKM load/hide/restore; module-level APatch path 14/14.
- Offline: 35/35 tests pass.
- Not verified: Magisk real-device cold boot, APatch real-device full chain, the other 7 KMI targets.
- Known gap: `sus_path` rules on deleted/recreated inodes stop hiding; the reattach prototype is not merged.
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

## License

- Scripts/installer/WebUI: **GPL-2.0** (`LICENSE`)
- Third-party binaries: `lib/susfs_guard_lkm-*.ko`, `bin/susfs_insmod` (GPL-2.0), `bin/ksu_susfs_good` (AGPL-3.0)
- Self-developed kernel module: `lib/pid_guard/<kmi>/generic_pid_guard.ko` (GPL-2.0), source `source/generic_pid_guard/`
- Copyright and licenses remain with the original authors; see [UPSTREAM.md](docs/UPSTREAM.md), `NOTICE` and `provenance.json`

---

**If you do not fully understand the risks, do not install this module.**
