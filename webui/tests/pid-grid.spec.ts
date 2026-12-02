// SPDX-License-Identifier: GPL-3.0-only
// PID 页统计网格：格子数为奇数时最后一项必须整行铺满，否则 2/3 列布局末尾留空洞。
// 另外「0 命中」提示不能放在网格里——它是个 <p>，会白白占掉一格。
import { beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount } from "@vue/test-utils";

const api = vi.hoisted(() => ({
  getPidBundle: vi.fn(),
  pgSave: vi.fn(),
  pgReload: vi.fn(),
  getStatus: vi.fn(),
}));
vi.mock("../src/api", () => api);

beforeEach(() => {
  vi.resetAllMocks();
  api.pgSave.mockResolvedValue("saved");
  api.pgReload.mockResolvedValue({ code: 0, stdout: "", stderr: "" });
  api.getStatus.mockResolvedValue({});
});

async function mountPid(status: Record<string, string>) {
  api.getPidBundle.mockResolvedValue({
    conf: "enabled=1\ntarget_uids=99000-99999\ntarget_comms=probe-*",
    status,
  });
  const { default: PidTab } = await import("../src/components/PidTab.vue");
  const wrapper = mount(PidTab);
  await flushPromises();
  return wrapper;
}

describe("PID 统计网格", () => {
  it("最后一项整行铺满，不留空格子", async () => {
    const w = await mountPid({ pid_guard_enabled: "1", pid_guard_matched: "1", pid_guard_comms: "probe-*" });
    const cells = w.findAll(".grid-stats > .stat");
    expect(cells.length).toBeGreaterThan(0);
    expect(cells[cells.length - 1].classes()).toContain("span-all");
    w.unmount();
  });

  it("0 命中提示在网格之外，不占格子", async () => {
    const w = await mountPid({ pid_guard_enabled: "1", pid_guard_matched: "0" });
    const hint = w.find(".hint");
    expect(hint.exists()).toBe(true);
    expect(hint.element.parentElement?.classList.contains("grid-stats")).toBe(false);
    w.unmount();
  });
});
