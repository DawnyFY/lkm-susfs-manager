// SPDX-License-Identifier: GPL-3.0-only
// 逐个开关点开 → 保存 → 检查实际提交的 config 里对应键是否为 1。
// 这个方法能抓「界面开了但没写进 payload」的静默丢失（用户看到的是保存后又自己关回去）。
import { beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";

const api = vi.hoisted(() => ({
  // RULE_ORDER 是值不是类型，漏了它组件 loadAll 会直接抛错、页面停在加载态
  RULE_ORDER: ["sus_path", "sus_path_loop", "hide_modules", "skip_hide", "sus_mount", "try_umount", "sus_map"],
  getBundle: vi.fn(), saveBundle: vi.fn(), saveBundleAndApply: vi.fn(), applyRules: vi.fn(), getStatus: vi.fn(),
  listKmis: vi.fn(), presetPaths: vi.fn(), importLegacy: vi.fn(), resetDefaults: vi.fn(),
  rescanScene: vi.fn(), getPropTargets: vi.fn(), setPropTargets: vi.fn(),
}));
vi.mock("../src/api", () => api);

const BASE = [
  "# 测试用配置",
  "auto_load=0", "hide_sus_mnts=0", "avc_spoof=0", "use_fork_lkm=0", "kernel_bl_hide=0",
  "prop_spoof=0", "susfs_log=0", "auto_try_umount=0", "skip_detection_paths=0",
  "hide_ksu_loop=0", "hide_revanced=0", "hide_custom_rom=0", "hide_compat_matrix=0",
  "hide_gapps=0", "hide_dex2oat=0", "hide_scene=0",
  "hide_vendor_sepolicy=0", "vold_isolation=0",
  "fake_cmdline=0", "spoof_uname=0", "replace_rules=0", "watchdog_minutes=0",
  "",
].join("\n");

const EMPTY_RULES = { sus_path: "", sus_path_loop: "", hide_modules: "", skip_hide: "", sus_mount: "", try_umount: "", sus_map: "" };

beforeEach(() => {
  vi.resetAllMocks();
  api.getBundle.mockResolvedValue({ config: BASE, rules: EMPTY_RULES });
  api.saveBundle.mockResolvedValue("saved");
  api.saveBundleAndApply.mockResolvedValue({ code: 0, stdout: "saved\nrules=16\napply_result=success\napply_code=0", stderr: "" });
  api.applyRules.mockResolvedValue({ code: 0, stdout: "", stderr: "" });
  api.getStatus.mockResolvedValue({});
  api.listKmis.mockResolvedValue([]);
  api.presetPaths.mockResolvedValue([]);
});

async function mountTab() {
  const { default: ConfigTab } = await import("../src/components/ConfigTab.vue");
  const w = mount(ConfigTab);
  await flushPromises();
  return w;
}

// 每个 checkbox 的顺序与页面一致；用 index 取，避免依赖文案
const SWITCHES = [
  "auto_load", "hide_sus_mnts", "avc_spoof", "use_fork_lkm", "kernel_bl_hide", "prop_spoof",
  "susfs_log", "auto_try_umount", "skip_detection_paths",
  "hide_ksu_loop", "hide_revanced", "hide_custom_rom", "hide_compat_matrix", "hide_gapps", "hide_dex2oat", "hide_scene",
  "hide_vendor_sepolicy", "vold_isolation", "fake_cmdline", "spoof_uname", "proc_view",
];

describe("配置页开关 → 保存 payload", () => {
  it("所有开关打开后都必须写进 config", async () => {
    const w = await mountTab();
    const boxes = w.findAll('input[type="checkbox"]');
    expect(boxes.length).toBe(SWITCHES.length);
    for (const b of boxes) await b.setValue(true);
    const save = w.findAll("button").find(b => !b.attributes("disabled") && /保存/.test(b.text()));
    expect(save, "找不到保存按钮").toBeTruthy();
    await save!.trigger("click");
    await flushPromises();
    const sent = api.saveBundleAndApply.mock.calls[0]?.[0] as string;
    expect(typeof sent).toBe("string");
    const missing = SWITCHES.filter(k => !new RegExp("^" + k + "=1$", "m").test(sent));
    expect(missing, "这些开关没被写入: " + missing.join(", ")).toEqual([]);
    // save_apply 已返回 rules=16，前端直接 mergeStatus，不再触发额外 getStatus
    expect(api.getStatus).not.toHaveBeenCalled();
    w.unmount();
  });

  it("编辑配置后显示未保存提示，保存后清除提示", async () => {
    const w = await mountTab();
    expect(w.find(".dirty-tag").exists()).toBe(false);
    await w.get('[data-testid="kernel_bl_hide"]').setValue(true);
    expect(w.find(".dirty-tag").exists()).toBe(true);
    const save = w.findAll("button").find(b => !b.attributes("disabled") && /保存/.test(b.text()));
    await save!.trigger("click");
    await flushPromises();
    expect(w.find(".dirty-tag").exists()).toBe(false);
    w.unmount();
  });
});
