import { ref } from "vue";

export type ThemeName = "cool" | "warm" | "newyear";
export type NavPos = "bottom" | "top";

const KEY = "ui_theme";
const PREV_KEY = "ui_theme_prev";
const NY_PROMPT_KEY = "ui_newyear_prompt_year";
const NAV_POS_KEY = "ui_nav_pos";

export const THEMES: Record<ThemeName, { light: string; dark: string }> = {
  cool: { light: "#f2f4f8", dark: "#08090c" },
  warm: { light: "#f3f3f0", dark: "#0a0a0c" },
  newyear: { light: "#faf5f2", dark: "#120a0b" },
};

export function isTheme(v: unknown): v is ThemeName {
  return v === "cool" || v === "warm" || v === "newyear";
}

// URL 参数优先（?theme=warm）：用于临时预览另一套主题，且不写 localStorage
export function themeFromQuery(): ThemeName | null {
  try {
    const q = new URLSearchParams(location.search).get("theme");
    return isTheme(q) ? q : null;
  } catch {
    return null;
  }
}

export function isNewYearSeason(now: Date = new Date()): boolean {
  const m = now.getMonth();
  const d = now.getDate();
  return (m === 11 && d === 31) || (m === 0 && d <= 3);
}

export function newYearSeasonKey(now: Date = new Date()): string {
  return String(now.getMonth() === 11 ? now.getFullYear() + 1 : now.getFullYear());
}

export function isNewYearThemeAvailable(now: Date = new Date()): boolean {
  return isNewYearSeason(now) || themeFromQuery() === "newyear";
}

export function previousNormalTheme(): "cool" | "warm" {
  try {
    const v = localStorage.getItem(PREV_KEY);
    if (v === "warm") return "warm";
  } catch {
    /* 忽略 */
  }
  return "cool";
}

export function currentTheme(now: Date = new Date()): ThemeName {
  const q = themeFromQuery();
  if (q) return q;
  try {
    const v = localStorage.getItem(KEY);
    if (v === "newyear") {
      return isNewYearSeason(now) ? "newyear" : previousNormalTheme();
    }
    if (v === "cool" || v === "warm") return v;
  } catch {
    /* localStorage 不可用时退回默认 */
  }
  return "cool";
}

export const activeTheme = ref<ThemeName>(currentTheme());

export function applyTheme(name: ThemeName): void {
  const t = THEMES[name] ?? THEMES.cool;
  const root = document.documentElement;
  root.setAttribute("data-theme", name);
  activeTheme.value = name;
  document.querySelectorAll('meta[name="theme-color"]').forEach((m) => {
    const dark = String((m as HTMLMetaElement).media || "").includes("dark");
    m.setAttribute("content", dark ? t.dark : t.light);
  });
}

export function setTheme(name: ThemeName): void {
  try {
    if (name === "newyear") {
      const stored = localStorage.getItem(KEY);
      const prev = stored === "cool" || stored === "warm" ? stored : activeTheme.value;
      if (prev === "cool" || prev === "warm") {
        localStorage.setItem(PREV_KEY, prev);
      }
    } else {
      localStorage.setItem(PREV_KEY, name);
    }
  } catch {
    /* 忽略写入失败 */
  }
  applyTheme(name);
  try {
    localStorage.setItem(KEY, name);
  } catch {
    /* 忽略写入失败 */
  }
}

export function shouldPromptNewYearTheme(now: Date = new Date()): boolean {
  if (!isNewYearSeason(now)) return false;
  if (themeFromQuery() !== null) return false;
  if (activeTheme.value === "newyear") return false;
  try {
    if (localStorage.getItem(NY_PROMPT_KEY) === newYearSeasonKey(now)) return false;
  } catch {
    return false;
  }
  return true;
}

export function markNewYearPromptSeen(now: Date = new Date()): void {
  try {
    localStorage.setItem(NY_PROMPT_KEY, newYearSeasonKey(now));
  } catch {
    /* 忽略写入失败 */
  }
}

export function isNavPos(v: unknown): v is NavPos {
  return v === "bottom" || v === "top";
}

export function navPosFromQuery(): NavPos | null {
  try {
    const q = new URLSearchParams(location.search).get("nav");
    return isNavPos(q) ? q : null;
  } catch {
    return null;
  }
}

export function currentNavPos(): NavPos {
  const q = navPosFromQuery();
  if (q) return q;
  try {
    const v = localStorage.getItem(NAV_POS_KEY);
    if (isNavPos(v)) return v;
  } catch {
    /* localStorage 不可用时退回默认 */
  }
  return "bottom";
}

export const activeNavPos = ref<NavPos>(currentNavPos());

export function applyNavPos(pos: NavPos): void {
  document.documentElement.setAttribute("data-nav-pos", pos);
  activeNavPos.value = pos;
}

export function setNavPos(pos: NavPos): void {
  applyNavPos(pos);
  try {
    localStorage.setItem(NAV_POS_KEY, pos);
  } catch {
    /* 忽略写入失败 */
  }
}
