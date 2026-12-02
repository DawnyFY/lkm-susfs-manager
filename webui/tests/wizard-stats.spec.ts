// SPDX-License-Identifier: GPL-3.0-only
// 向导完成时：setStats 失败不能既记错误又弹「完成」。
// 旧实现里 catch 只写了 err.value，紧接着仍然 setBanner("ok") 并推进到完成步，
// 于是配置保存成功、统计开关却没写进去，用户看到的是「完成」。
import { beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";
import { state } from "../src/store";

const api = vi.hoisted(() => ({
  getBundle: vi.fn(),
  listKmis: vi.fn(),
  presetPaths: vi.fn(),
  saveBundle: vi.fn(),
  setStats: vi.fn(),
  getStatus: vi.fn(),
  applyRules: vi.fn(),
}));
vi.mock("../src/api", () => api);

beforeEach(() => {
  vi.resetAllMocks();
  state.banner = { kind: "", text: "" };
  state.status = {};
  // 最后一步的「保存并应用」要靠 rulesReady(rules) 解锁，rules 不能为空
  api.getBundle.mockResolvedValue({ config: "auto_load=1\n", rules: { sus_path: "/data/local/tmp/x" } });
  api.listKmis.mockResolvedValue([]);
  api.presetPaths.mockResolvedValue([]);
  api.saveBundle.mockResolvedValue("saved");
  api.getStatus.mockResolvedValue({});
  api.applyRules.mockResolvedValue({ code: 0, stdout: "", stderr: "" });
});

async function finishWizard() {
  const { default: Wizard } = await import("../src/components/Wizard.vue");
  const wrapper = mount(Wizard);
  await flushPromises();
  // 逐步点到底：每步都有「下一步」，最后一步是保存并应用
  for (let i = 0; i < 4; i++) {
    const next = wrapper.findAll("button").find((b) => !b.attributes("disabled") && b.classes().includes("primary"));
    if (!next) break;
    await next.trigger("click");
    await flushPromises();
  }
  // 最后一步：保存并应用
  const apply = wrapper.findAll("button").find((b) => !b.attributes("disabled") && b.classes().includes("primary"));
  expect(apply, "向导最后一步的保存按钮应可用").toBeTruthy();
  await apply!.trigger("click");
  await flushPromises();
  return wrapper;
}

describe("向导完成反馈", () => {
  it("统计开关写入失败时不显示完成，而是给出错误提示", async () => {
    api.setStats.mockRejectedValue(new Error("stats write failed"));
    const wrapper = await finishWizard();
    expect(state.banner.kind).toBe("err");
    expect(state.banner.text).toContain("stats write failed");
    wrapper.unmount();
  });

  it("统计开关正常时显示完成", async () => {
    api.setStats.mockResolvedValue("ok");
    const wrapper = await finishWizard();
    expect(state.banner.kind).toBe("ok");
    wrapper.unmount();
  });
});