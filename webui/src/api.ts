import { CTL, PG_CTL, b64Encode, exec, execCode, parseKV, splitLines, type ExecResult } from "./bridge";

export type RuleName =
  | "sus_path"
  | "sus_path_loop"
  | "hide_modules"
  | "skip_hide"
  | "sus_mount"
  | "try_umount"
  | "sus_map";

// set_bundle 的段顺序，必须与 ctl.sh 注释一致
export const RULE_ORDER: RuleName[] = [
  "sus_path",
  "sus_path_loop",
  "hide_modules",
  "skip_hide",
  "sus_mount",
  "try_umount",
  "sus_map",
];

export type Status = Record<string, string>;

export interface AppEntry {
  package: string;
  label: string;
  icon: string;
  system: boolean;
}

function b64Text(s: string): string {
  try {
    const bin = atob(s);
    const bytes = Uint8Array.from(bin, (c) => c.charCodeAt(0));
    return new TextDecoder("utf-8", { fatal: false }).decode(bytes);
  } catch {
    return "";
  }
}

const APPLIST_CMD = "CLASSPATH=/data/adb/modules/susfs_allinone/bin/applist.dex app_process /system/bin AppListHelper2";

function decodeIconData(raw: string): string {
  if (!raw) return "";
  if (raw.startsWith("webp:")) return "data:image/webp;base64," + raw.slice(5);
  return "data:image/png;base64," + raw;
}

function parseAppListLines(raw: string): AppEntry[] {
  const seen = new Set<string>();
  const entries: AppEntry[] = [];
  for (const line of raw.split(/\r?\n/)) {
    const parts = line.split("\t");
    if (parts.length < 2 || !parts[0]) continue;
    const pkg = b64Text(parts[0]);
    if (!pkg || seen.has(pkg)) continue;
    seen.add(pkg);
    const label = b64Text(parts[1] || "") || pkg;
    entries.push({
      package: pkg,
      label,
      icon: decodeIconData(parts[2] || ""),
      system: parts[3] === "1",
    });
  }
  return entries;
}

function parsePmPackages(raw: string): Set<string> {
  const set = new Set<string>();
  for (const line of raw.split(/\r?\n/)) {
    const m = line.trim().match(/^package:(.+)$/);
    if (m) set.add(m[1].trim());
  }
  return set;
}

export async function listInstalledPackagesFast(): Promise<AppEntry[]> {
  let raw = "";
  try {
    raw = await exec("pm list packages 2>/dev/null", 12000);
  } catch {
    raw = await exec("cmd package list packages 2>/dev/null", 12000);
  }
  let sysRaw = "";
  try {
    sysRaw = await exec("pm list packages -s 2>/dev/null", 10000);
  } catch {
    sysRaw = "";
  }
  const sysSet = parsePmPackages(sysRaw);
  let userSet = new Set<string>();
  if (!sysSet.size) {
    try {
      userSet = parsePmPackages(await exec("pm list packages -3 2>/dev/null", 10000));
    } catch {
      userSet = new Set<string>();
    }
  }
  const all = new Set<string>([...parsePmPackages(raw), ...sysSet, ...userSet]);
  return Array.from(all)
    .sort()
    .map((pkg) => ({
      package: pkg,
      label: pkg,
      icon: "",
      system: sysSet.size ? sysSet.has(pkg) : userSet.size ? !userSet.has(pkg) : false,
    }));
}

export async function listAppNames(): Promise<AppEntry[]> {
  const raw = await exec(`${APPLIST_CMD} --names 2>/dev/null`, 20000);
  return parseAppListLines(raw);
}

export const VALID_PKG_RE = /^[A-Za-z0-9_][A-Za-z0-9_.-]*$/;

export async function fetchAppIcons(pkgs: string[]): Promise<Record<string, { icon: string; label?: string }>> {
  const valid = pkgs.filter((p) => VALID_PKG_RE.test(p) && !p.includes("..") && !p.endsWith("."));
  if (!valid.length) return {};
  const raw = await exec(`${APPLIST_CMD} --icons ${valid.join(" ")} 2>/dev/null`, 12000);
  const out: Record<string, { icon: string; label?: string }> = {};
  for (const entry of parseAppListLines(raw)) {
    out[entry.package] = { icon: entry.icon, label: entry.label };
  }
  return out;
}

export async function listInstalledApps(): Promise<AppEntry[]> {
  try {
    const entries = parseAppListLines(await exec(`${APPLIST_CMD} 2>/dev/null`, 45000));
    if (entries.length) return entries;
  } catch {
    /* fall through to the package-name only fallback */
  }
  return listInstalledPackagesFast();
}

export async function getStatus(): Promise<Status> {
  return parseKV(await exec(`${CTL} status`));
}

export async function applyRules(): Promise<ExecResult> {
  // 0 = 全成功；5 = 部分规则失败（前端按部分成功展示）
  return execCode(`${CTL} apply`);
}

const EMPTY_RULES = (): Record<RuleName, string> => ({
  sus_path: "",
  sus_path_loop: "",
  hide_modules: "",
  skip_hide: "",
  sus_mount: "",
  try_umount: "",
  sus_map: "",
});

// ctl.sh get_bundle 的输出：每行 name:b64（base64 去掉了换行）
export function parseBundle(raw: string): { config: string; rules: Record<RuleName, string> } {
  const rules: Record<RuleName, string> = EMPTY_RULES();
  const required = ["config", ...RULE_ORDER];
  const seen = new Set<string>();
  let config = "";
  for (const line of raw.split(/\r?\n/)) {
    const i = line.indexOf(":");
    if (i <= 0) continue;
    const name = line.slice(0, i);
    if (!required.includes(name)) continue;
    if (seen.has(name)) throw new Error(`Invalid bundle: duplicate ${name}`);
    seen.add(name);
    const encoded = line.slice(i + 1);
    let text: string;
    try {
      if (!/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(encoded)) {
        throw new Error("Invalid base64");
      }
      const bin = atob(encoded);
      if (btoa(bin) !== encoded) throw new Error("Non-canonical base64");
      const bytes = Uint8Array.from(bin, char => char.charCodeAt(0));
      text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
    } catch {
      throw new Error(`Invalid bundle: invalid encoding in ${name}`);
    }
    if (name === "config") config = text;
    else rules[name as RuleName] = text;
  }
  const missing = required.filter(name => !seen.has(name));
  if (missing.length) throw new Error(`Invalid bundle: missing ${missing.join(", ")}`);
  return { config, rules };
}

export async function getBundle(): Promise<{ config: string; rules: Record<RuleName, string> }> {
  return parseBundle(await exec(`${CTL} get_bundle`));
}

// 线格式必须是双层编码：每段先 base64（得到不含换行的单行），再用 | 拼接，最后整体 base64。
// ctl.sh 那边是「整体解码 → cut -d| 取段 → 每段再 base64 -d」，而 cut 是行敏感的：
// 若只做单层编码，config 里的换行会把 bundle 拆成多行，cut 逐行取段 → 每段都是垃圾，
// toybox 的 base64 -d 对垃圾输入仍返回 0 → 8 个文件全被写成 0 字节（1.2.8 曾出现此回归）。
export function buildBundlePayload(configText: string, rules: Record<RuleName, string>): string {
  // 段格式：<解码后字节数>:<base64>。长度让 ctl.sh 能识别「base64 4 字符边界截断」——
  // 那种截断后仍是合法 base64，解出来只是内容前缀，校验和/重编码都一致。
  const inner = [configText, ...RULE_ORDER.map((r) => rules[r] ?? "")]
    .map((v) => `${new TextEncoder().encode(v).length}:${b64Encode(v)}`)
    .join("|");
  return b64Encode(inner);
}

export async function saveBundle(configText: string, rules: Record<RuleName, string>): Promise<string> {
  return exec(`${CTL} set_bundle '${buildBundlePayload(configText, rules)}'`);
}

// 「保存并应用」合并成一次 WebView 往返：以前是 set_bundle → apply → status 三次，
// 每次 ksu.exec 都有固定开销，实测把 3 秒的活儿拖成半分钟。
export async function saveBundleAndApply(
  configText: string,
  rules: Record<RuleName, string>,
): Promise<ExecResult> {
  return execCode(`${CTL} save_apply '${buildBundlePayload(configText, rules)}'`);
}

export async function getLogs(): Promise<string> {
  return exec(`${CTL} log`);
}

export async function exportLog(): Promise<string> {
  return exec(`${CTL} export_log`);
}

/** 清理日志：当前日志轮转为 .1 备份，新日志从分隔头开始 */
export async function clearLog(): Promise<string> {
  return exec(`${CTL} clear_log`);
}

export interface PresetPath {
  path: string;
  /** 设备上是否真的存在（不存在就没必要隐藏） */
  exists: boolean;
  /** 是否已经写进 sus_path */
  configured: boolean;
}

// 强制指定 KMI 的候选：模块实际打包的 .ko，避免手输拼错（与 1.2.7 的 list_kmis 一致）
export async function listKmis(): Promise<string[]> {
  return splitLines(await exec(`${CTL} list_kmis`))
    .map((l) => l.trim())
    .filter(Boolean);
}

export async function presetPaths(): Promise<PresetPath[]> {
  const raw = await exec(`${CTL} preset_paths`);
  return splitLines(raw)
    .map((l) => l.trim())
    .filter(Boolean)
    .map((l) => {
      const parts = l.split(String.fromCharCode(9));
      // 三列：path<TAB>exists<TAB>in_rules（旧版只有两列，第二列当存在性）
      return {
        path: parts[0] || "",
        exists: parts[1] === "1",
        configured: parts[2] === undefined ? false : parts[2] === "1",
      };
    })
    .filter((p) => p.path);
}

export async function rescanScene(): Promise<string> {
  return exec(`${CTL} rescan_scene`);
}

export async function importLegacy(): Promise<string> {
  return exec(`${CTL} import_legacy`);
}

export async function resetDefaults(): Promise<string> {
  return exec(`${CTL} reset_defaults`);
}

export async function setStats(on: boolean): Promise<string> {
  return exec(`${CTL} set_stats ${on ? "1" : "0"}`);
}

export async function reportInstall(): Promise<ExecResult> {
  return execCode(`${CTL} report_install`);
}

// ctl.sh pid_guard_bundle 的输出：首行 conf:<b64>，其后是 pid_guard_* 状态字段
export function parsePidBundle(raw: string): { conf: string; status: Record<string, string> } {
  const lines = splitLines(raw);
  let conf = "";
  const rest: string[] = [];
  for (const line of lines) {
    if (line.startsWith("conf:")) {
      const b64 = line.slice(5).trim();
      if (b64) {
        try {
          const bin = atob(b64);
          const bytes = new Uint8Array(bin.length);
          for (let k = 0; k < bin.length; k++) bytes[k] = bin.charCodeAt(k);
          conf = new TextDecoder().decode(bytes);
        } catch {
          conf = "";
        }
      }
      continue;
    }
    rest.push(line);
  }
  return { conf, status: parseKV(rest.join(String.fromCharCode(10))) };
}

// PID 隐藏页原来要 2 次往返（pid_guard_ctl get + 完整 status），且 status 很重
export async function getPidBundle(): Promise<{ conf: string; status: Record<string, string> }> {
  return parsePidBundle(await exec(`${CTL} pid_guard_bundle`));
}

export async function pgSave(confText: string): Promise<string> {
  return exec(`${PG_CTL} set_b64 '${b64Encode(confText)}'`);
}

export async function pgReload(): Promise<ExecResult> {
  return execCode(`${CTL} pid_guard_reload`);
}

export async function loadAndApply(): Promise<ExecResult> {
  // ctl load already applies rules and returns the apply result.
  return execCode(`${CTL} load`);
}

export async function resumeAutoload(): Promise<ExecResult> {
  return execCode(`${CTL} resume_autoload`);
}

export type DiagnosticCommand = "loadstatus" | "doctor" | "compat";
export async function getDiagnostic(command: DiagnosticCommand): Promise<ExecResult> {
  if (!["loadstatus", "doctor", "compat"].includes(command)) throw new Error("Unknown diagnostic command");
  return execCode(`${CTL} ${command}`);
}

export interface Announcement {
  summary?: string;
  items?: string[];
  updated?: string;
  link?: string;
}

// 公告：60 秒缓存 + 静默失败（离线/无网时不影响任何功能）
const ANNOUNCE_URL = "https://susfs.stdawns.top/announcement.json";
const ANNOUNCE_TTL = 60 * 1000;

// 拉不到远程公告时的内置兜底：至少让用户看到交流群入口与版本要点
const ANNOUNCE_FALLBACK: Announcement = {
  summary: "交流群：QQ 1019737433。模块使用、规则配置与日志排查都可以在群里问。",
  items: [
    "QQ 交流群：1019737433（加入链接 https://qm.qq.com/q/I1aYPXoIiy）",
    "Bug 与功能请求请走 GitHub Issues：https://github.com/DawnyFY/lkm-susfs-manager/issues",
    "发布页与校验值：https://susfs.stdawns.top/",
  ],
  updated: "2026-11-20",
  link: "https://qm.qq.com/q/I1aYPXoIiy",
};

export async function getAnnouncement(): Promise<Announcement | null> {
  try {
    const raw = localStorage.getItem("announce_cache");
    if (raw) {
      const cached = JSON.parse(raw) as { at: number; data: Announcement };
      if (Date.now() - cached.at < ANNOUNCE_TTL) return cached.data;
    }
  } catch {
    /* 缓存损坏就重新拉 */
  }
  try {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 6000);
    const res = await fetch(ANNOUNCE_URL, { cache: "no-store", signal: ctrl.signal });
    clearTimeout(timer);
    if (!res.ok) return ANNOUNCE_FALLBACK;
    const data = (await res.json()) as Announcement;
    try {
      localStorage.setItem("announce_cache", JSON.stringify({ at: Date.now(), data }));
    } catch {
      /* 存不下就算了 */
    }
    return data;
  } catch {
    return ANNOUNCE_FALLBACK;
  }
}

// --- 属性区重写（spoof_prop 层） -------------------------------------------------
// 目标值文件决定"改成什么"，config.ini 里的 prop_spoof 决定"要不要改"。
// 后端在 prop_spoof=1 时写入参数会顺带重新应用，所以这里不需要再调 apply。

export type PropSpoofBundle = {
  requested: string;
  supported: string;
  records: string;
  targets_present: string;
};

export async function getPropSpoofBundle(): Promise<PropSpoofBundle> {
  const kv = parseKV(await exec(`${CTL} prop_spoof_bundle`));
  return {
    requested: kv.requested ?? "0",
    supported: kv.supported ?? "0",
    records: kv.records ?? "0",
    targets_present: kv.targets_present ?? "0",
  };
}

// 保存配置后立即让两个内核开关生效；整轮 apply 会重建全部规则，这里只需要写参数。
export async function applyKernelSwitches(): Promise<ExecResult> {
  return execCode(`${CTL} switches_apply`);
}

export async function getPropTargets(): Promise<string> {
  return await exec(`${CTL} prop_targets_get`);
}

export async function setPropTargets(text: string): Promise<ExecResult> {
  return execCode(`${CTL} prop_targets_set '${b64Encode(text)}'`);
}
