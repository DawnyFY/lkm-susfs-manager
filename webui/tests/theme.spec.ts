import { beforeEach, describe, expect, it } from "vitest";
import {
  activeNavPos,
  activeTheme,
  applyNavPos,
  applyTheme,
  currentNavPos,
  currentTheme,
  isNavPos,
  isNewYearSeason,
  isNewYearThemeAvailable,
  isTheme,
  markNewYearPromptSeen,
  newYearSeasonKey,
  previousNormalTheme,
  setNavPos,
  setTheme,
  shouldPromptNewYearTheme,
} from "../src/theme";

describe("主题", () => {
  beforeEach(() => {
    localStorage.clear();
    document.documentElement.removeAttribute("data-theme");
    document.documentElement.removeAttribute("data-nav-pos");
    history.replaceState(null, "", "/");
    applyTheme("cool");
    applyNavPos("bottom");
  });

  it("非法值不认", () => {
    expect(isTheme("cool")).toBe(true);
    expect(isTheme("warm")).toBe(true);
    expect(isTheme("newyear")).toBe(true);
    expect(isTheme("dark")).toBe(false);
    expect(isTheme(null)).toBe(false);
  });

  it("默认冷蓝", () => {
    expect(currentTheme()).toBe("cool");
  });

  it("写入后能读回并落到 data-theme", () => {
    setTheme("warm");
    expect(currentTheme()).toBe("warm");
    expect(document.documentElement.getAttribute("data-theme")).toBe("warm");
  });

  it("applyTheme 不改 localStorage", () => {
    applyTheme("warm");
    expect(localStorage.getItem("ui_theme")).toBeNull();
  });

  it("元旦时间窗口与季节键判定", () => {
    expect(isNewYearSeason(new Date(2026, 11, 30))).toBe(false);
    expect(isNewYearSeason(new Date(2026, 11, 31))).toBe(true);
    expect(isNewYearSeason(new Date(2027, 0, 1))).toBe(true);
    expect(isNewYearSeason(new Date(2027, 0, 3))).toBe(true);
    expect(isNewYearSeason(new Date(2027, 0, 4))).toBe(false);

    expect(newYearSeasonKey(new Date(2026, 11, 31))).toBe("2027");
    expect(newYearSeasonKey(new Date(2027, 0, 1))).toBe("2027");
    expect(newYearSeasonKey(new Date(2027, 0, 3))).toBe("2027");
    expect(newYearSeasonKey(new Date(2027, 11, 31))).toBe("2028");
  });

  it("支持元旦红金主题并同步响应式 activeTheme，窗口外回退原主题", () => {
    setTheme("warm");
    setTheme("newyear");
    expect(previousNormalTheme()).toBe("warm");
    expect(activeTheme.value).toBe("newyear");
    expect(document.documentElement.getAttribute("data-theme")).toBe("newyear");

    expect(currentTheme(new Date(2026, 11, 31))).toBe("newyear");
    expect(currentTheme(new Date(2027, 0, 3))).toBe("newyear");
    expect(currentTheme(new Date(2026, 11, 30))).toBe("warm");
    expect(currentTheme(new Date(2027, 0, 4))).toBe("warm");
  });

  it("未记录前主题时窗口外回退到冷蓝", () => {
    localStorage.setItem("ui_theme", "newyear");
    expect(currentTheme(new Date(2026, 11, 30))).toBe("cool");
    expect(currentTheme(new Date(2026, 11, 31))).toBe("newyear");
  });

  it("?theme=newyear 允许在窗口外临时预览", () => {
    history.replaceState(null, "", "/?theme=newyear");
    expect(isNewYearThemeAvailable(new Date(2026, 11, 30))).toBe(true);
    expect(currentTheme(new Date(2026, 11, 30))).toBe("newyear");
    expect(shouldPromptNewYearTheme(new Date(2026, 11, 31))).toBe(false);
  });

  it("元旦弹窗提示每季仅触发一次且不重复打扰", () => {
    expect(shouldPromptNewYearTheme(new Date(2026, 11, 30))).toBe(false);
    expect(shouldPromptNewYearTheme(new Date(2027, 0, 4))).toBe(false);
    expect(shouldPromptNewYearTheme(new Date(2026, 11, 31))).toBe(true);

    markNewYearPromptSeen(new Date(2026, 11, 31));
    expect(shouldPromptNewYearTheme(new Date(2026, 11, 31))).toBe(false);
    expect(shouldPromptNewYearTheme(new Date(2027, 0, 1))).toBe(false);
    expect(shouldPromptNewYearTheme(new Date(2027, 0, 3))).toBe(false);
    expect(shouldPromptNewYearTheme(new Date(2027, 11, 31))).toBe(true);
  });

  it("导航栏位置独立于主题并支持持久化与 URL 预览", () => {
    expect(isNavPos("bottom")).toBe(true);
    expect(isNavPos("top")).toBe(true);
    expect(isNavPos("left")).toBe(false);
    expect(isNavPos(null)).toBe(false);

    expect(currentNavPos()).toBe("bottom");
    setNavPos("top");
    expect(currentNavPos()).toBe("top");
    expect(activeNavPos.value).toBe("top");
    expect(document.documentElement.getAttribute("data-nav-pos")).toBe("top");
    expect(localStorage.getItem("ui_nav_pos")).toBe("top");

    // 切换任何主题均不得改变导航栏位置
    setTheme("warm");
    setTheme("cool");
    setTheme("newyear");
    expect(activeNavPos.value).toBe("top");
    expect(document.documentElement.getAttribute("data-nav-pos")).toBe("top");

    // applyNavPos 不写 localStorage
    localStorage.clear();
    applyNavPos("top");
    expect(localStorage.getItem("ui_nav_pos")).toBeNull();

    // ?nav=top 允许临时预览
    history.replaceState(null, "", "/?nav=top");
    applyNavPos("bottom");
    expect(currentNavPos()).toBe("top");
  });
});
