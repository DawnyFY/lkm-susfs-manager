// config.ini 是纯 KEY=VALUE（不会被 source）。这里只做文本级读写，
// 保留注释与未知键，避免 WebUI 保存时把用户手写的内容抹掉。

function escapeRe(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

export function getIni(text: string, key: string, fallback = ""): string {
  // 容忍等号两侧的空格（手改过的配置、或旧版本写出的 "key = value"）。
  // 只认 ^key= 的话，这类行会读不到 → 界面回退默认值，看起来就是「开关自己关掉了」。
  const re = new RegExp("^[ \\t]*" + escapeRe(key) + "[ \\t]*=(.*)$", "m");
  const m = String(text || "").match(re);
  if (!m) return fallback;
  // 与后端 cfg_get 对齐：剥掉「空白 + #」之后的行内注释。
  // 否则 auto_load=1 # off 在界面读成 "1 # off"（显示为关），后端读成 1（实际开），
  // 用户一保存就把 0 写回去。值本身以 # 开头（#1 SMP PREEMPT）不受影响。
  return m[1].replace(/[ \t]#.*$/, "").trim();
}

// 缺键时的默认值，必须与 module/config/config.ini.default 一致。
// 曾经非布尔键以外一律回退空串，isOn("")===false，于是「设备上缺这个键」
// 被当成「用户关掉了」：打开配置页随便保存一次，默认开启的功能就被写成 0。
export const BOOL_DEFAULT_ON = new Set(["auto_load", "hide_sus_mnts", "skip_detection_paths"]);

export function configDefault(key: string): string {
  if (key === "watchdog_minutes" || key === "replace_rules") return "0";
  if (["manager_name", "fake_cmdline_value", "force_kmi", "spoof_uname_release", "spoof_uname_version", "priority_uid_filter", "hidden_apps"].includes(key)) {
    return "";
  }
  return BOOL_DEFAULT_ON.has(key) ? "1" : "0";
}

export function setIni(text: string, key: string, value: string): string {
  const lines = String(text || "").replace(/\r\n/g, "\n").split("\n");
  // 同样容忍空格；命中后整行改写为规范形式 key=value，顺带把旧写法「治好」
  const re = new RegExp("^[ \\t]*" + escapeRe(key) + "[ \\t]*=");
  let hit = false;
  const out = lines.map((line) => {
    if (!hit && re.test(line)) {
      hit = true;
      return key + "=" + value;
    }
    return line;
  });
  if (!hit) {
    while (out.length && out[out.length - 1] === "") out.pop();
    out.push(key + "=" + value, "");
  }
  return out.join("\n");
}

// 非注释、非空行计数（规则文件的「N 条」用它）
export function countRules(text: string): number {
  return String(text || "")
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l && !l.startsWith("#")).length;
}

// 与内核 parse_list / pid_guard_ctl.sh / pid_guard.sh 保持完全一致的 comm 通配规则：
// 1) 仅允许字符 [A-Za-z0-9_,.:/@+*-]，禁止空项；
// 2) * 只允许作为单个尾部通配；
// 3) 前缀长度须在 4..15（TASK_COMM_LEN-1）；
// 4) 至少含 3 个 ASCII 字母数字；
// 5) 小写并去掉末尾 ._-/: 后不能命中泛用前缀黑名单。
const PG_GENERIC_PREFIXES = new Set([
  "com", "org", "net", "app", "android", "system",
  "vendor", "zygote", "kworker", "init", "binder",
  "media", "thread", "surface",
]);
const PG_COMM_CHAR_RE = /^[A-Za-z0-9_,.:/@+*-]+$/;
const PG_EXCL_CHAR_RE = /^[A-Za-z0-9_,.:/@+-]+$/;

export function normalizeCsv(raw: string): string {
  return String(raw || "")
    .trim()
    .split(",")
    .map((p) => p.trim())
    .join(",");
}

export function validatePidUids(raw: string): { ok: true } | { ok: false; token: string } {
  const s = String(raw || "").trim();
  if (!s) return { ok: true };
  if (s.includes(" ") || s.includes("\t")) return { ok: false, token: s };
  const parts = s.split(",");
  if (parts.length > 16) return { ok: false, token: s };
  for (const tok of parts) {
    if (!tok || !/^\d+(?:-\d+)?$/.test(tok)) return { ok: false, token: tok || s };
    if (tok.includes("-")) {
      const [loS, hiS] = tok.split("-");
      if (loS.length > 10 || hiS.length > 10) return { ok: false, token: tok };
      const lo = Number(loS);
      const hi = Number(hiS);
      if (lo > 4294967295 || hi > 4294967295 || lo > hi) return { ok: false, token: tok };
    } else if (tok.length > 10 || Number(tok) > 4294967295) {
      return { ok: false, token: tok };
    }
  }
  return { ok: true };
}

export function validatePidExcludes(raw: string): { ok: true } | { ok: false; token: string } {
  const s = String(raw || "").trim();
  if (!s) return { ok: true };
  if (!PG_EXCL_CHAR_RE.test(s) || s.startsWith(",") || s.endsWith(",") || s.includes(",,")) {
    return { ok: false, token: s };
  }
  return { ok: true };
}

export function validatePidComms(
  raw: string
): { ok: true } | { ok: false; code: "pos" | "broad" | "char"; token: string } {
  const s = String(raw || "").trim();
  if (!s) return { ok: true };
  if (!PG_COMM_CHAR_RE.test(s) || s.startsWith(",") || s.endsWith(",") || s.includes(",,")) {
    return { ok: false, code: "char", token: s };
  }
  for (const tok of s.split(",")) {
    if (!tok.includes("*")) continue;
    if (!tok.endsWith("*")) return { ok: false, code: "pos", token: tok };
    const rest = tok.slice(0, -1);
    if (!rest || rest.includes("*")) return { ok: false, code: "pos", token: tok };
    if (rest.length < 4 || rest.length >= 16) return { ok: false, code: "broad", token: tok };
    const alnum = rest.replace(/[^A-Za-z0-9]/g, "");
    if (alnum.length < 3) return { ok: false, code: "broad", token: tok };
    const base = rest.toLowerCase().replace(/[._\-/:]+$/g, "");
    if (PG_GENERIC_PREFIXES.has(base)) return { ok: false, code: "broad", token: tok };
  }
  return { ok: true };
}

// PID 配置写回：保持固定键顺序与注释，只替换值
export function pidConfBuild(base: {
  enabled: number;
  uids: string;
  comms: string;
  excludes: string;
  backend_mode?: "auto" | "fp" | "kretprobe";
}): string {
  const mode = base.backend_mode === "fp" || base.backend_mode === "kretprobe" ? base.backend_mode : "auto";
  return (
    [
      "# Probe PID Guard（可选组件，默认关闭；打开后开机自动加载）",
      "# 1.2.8 起默认 0：需要时在 WebUI「PID 隐藏」页开启，或在下面改成 1",
      "enabled=" + (base.enabled ? 1 : 0),
      "# comma-separated UID ranges",
      "target_uids=" + base.uids,
      "# comma-separated comm prefixes, * suffix allowed",
      "target_comms=" + base.comms,
      "# never match these comms",
      "exclude_comms=" + base.excludes,
      "# hook backend: auto, fp, or kretprobe",
      "backend_mode=" + mode,
    ].join("\n") + "\n"
  );
}