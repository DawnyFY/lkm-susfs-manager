// SPDX-License-Identifier: GPL-3.0-only
import { mount, flushPromises } from "@vue/test-utils";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import App from "../src/App.vue";
import AboutTab from "../src/components/AboutTab.vue";
import { activeNavPos, activeTheme, applyNavPos, applyTheme } from "../src/theme";

describe("元旦限定主题显示与弹窗引导", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    localStorage.clear();
    localStorage.setItem("wizard_done_v1", "1");
    document.documentElement.removeAttribute("data-theme");
    history.replaceState(null, "", "/");
    applyTheme("cool");
    applyNavPos("bottom");
    (window as unknown as { ksu?: { exec: (cmd: string, opts: string, cb: string) => void } }).ksu = {
      exec: (_cmd: string, _opts: string, cb: string) => {
        const fn = (window as unknown as Record<string, (rc: number, out: string, err: string) => void>)[cb];
        if (fn) fn(0, "", "");
      },
    };
    vi.stubGlobal(
      "fetch",
      vi.fn(() => Promise.resolve({ ok: false, json: () => Promise.resolve({}) })),
    );
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
    delete (window as unknown as { ksu?: unknown }).ksu;
  });

  it("关于页在非元旦窗口隐藏元旦主题按钮，在 12 月 31 日显示", () => {
    vi.setSystemTime(new Date(2026, 11, 30, 14, 0, 0));
    const wOff = mount(AboutTab);
    expect(wOff.text()).not.toContain("元旦红金");
    wOff.unmount();

    vi.setSystemTime(new Date(2026, 11, 31, 9, 0, 0));
    const wOn = mount(AboutTab);
    expect(wOn.text()).toContain("元旦红金");
    wOn.unmount();
  });

  it("12 月 30 日不弹窗，12 月 31 日弹窗并可确认切换到元旦主题且本季不再重复弹出", async () => {
    vi.setSystemTime(new Date(2026, 11, 30, 14, 0, 0));
    const wOff = mount(App);
    await flushPromises();
    expect(wOff.find('[role="dialog"]').exists()).toBe(false);
    wOff.unmount();

    vi.setSystemTime(new Date(2026, 11, 31, 9, 0, 0));
    const wOn = mount(App);
    await flushPromises();
    const dlg = wOn.find('[role="dialog"]');
    expect(dlg.exists()).toBe(true);
    expect(dlg.text()).toContain("元旦限定主题上线");

    const buttons = dlg.findAll("button");
    const applyBtn = buttons.find((b) => b.text().includes("切换元旦主题"));
    expect(applyBtn).toBeDefined();
    await applyBtn!.trigger("click");
    await flushPromises();

    expect(activeTheme.value).toBe("newyear");
    expect(document.documentElement.getAttribute("data-theme")).toBe("newyear");
    expect(localStorage.getItem("ui_theme")).toBe("newyear");
    expect(localStorage.getItem("ui_theme_prev")).toBe("cool");
    expect(localStorage.getItem("ui_newyear_prompt_year")).toBe("2027");
    expect(wOn.find('[role="dialog"]').exists()).toBe(false);
    wOn.unmount();

    const wAgain = mount(App);
    await flushPromises();
    expect(wAgain.find('[role="dialog"]').exists()).toBe(false);
    wAgain.unmount();
  });

  it("点击暂不切换保留当前主题并记录本季已提示", async () => {
    vi.setSystemTime(new Date(2026, 11, 31, 9, 0, 0));
    applyTheme("warm");
    localStorage.setItem("ui_theme", "warm");

    const w = mount(App);
    await flushPromises();
    const dlg = w.find('[role="dialog"]');
    expect(dlg.exists()).toBe(true);

    const skipBtn = dlg.findAll("button").find((b) => b.text().includes("暂不切换"));
    expect(skipBtn).toBeDefined();
    await skipBtn!.trigger("click");
    await flushPromises();

    expect(activeTheme.value).toBe("warm");
    expect(localStorage.getItem("ui_theme")).toBe("warm");
    expect(localStorage.getItem("ui_newyear_prompt_year")).toBe("2027");
    expect(w.find('[role="dialog"]').exists()).toBe(false);
    w.unmount();
  });

  it("关于页可独立切换导航栏位置且不受主题切换影响", async () => {
    const w = mount(AboutTab);
    expect(w.text()).toContain("导航栏位置");
    const topBtn = w.findAll("button").find((b) => b.text().trim() === "顶部");
    expect(topBtn).toBeDefined();
    await topBtn!.trigger("click");
    expect(activeNavPos.value).toBe("top");
    expect(document.documentElement.getAttribute("data-nav-pos")).toBe("top");
    expect(localStorage.getItem("ui_nav_pos")).toBe("top");

    const warmBtn = w.findAll("button").find((b) => b.text().includes("暖灰"));
    expect(warmBtn).toBeDefined();
    await warmBtn!.trigger("click");
    expect(activeTheme.value).toBe("warm");
    expect(activeNavPos.value).toBe("top");
    expect(document.documentElement.getAttribute("data-nav-pos")).toBe("top");
    w.unmount();
  });
});
