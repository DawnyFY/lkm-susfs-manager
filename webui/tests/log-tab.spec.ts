import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount, type VueWrapper } from "@vue/test-utils";

const api = vi.hoisted(() => ({ getLogs: vi.fn(), clearLog: vi.fn(), exportLog: vi.fn() }));
vi.mock("../src/api", () => api);
let wrapper: VueWrapper | undefined;

beforeEach(() => {
  vi.resetModules();
  vi.resetAllMocks();
  api.getLogs.mockResolvedValue("old log");
  api.clearLog.mockResolvedValue("cleared=1");
});
afterEach(() => {
  wrapper?.unmount();
  wrapper = undefined;
  vi.clearAllTimers();
  vi.useRealTimers();
});

async function openLog() {
  const { default: LogTab } = await import("../src/components/LogTab.vue");
  const store = await import("../src/store");
  wrapper = mount(LogTab);
  await flushPromises();
  return store;
}

describe("日志页异步恢复", () => {
  it("确认清理后刷新并释放队列和 busy", async () => {
    const store = await openLog();
    api.getLogs.mockResolvedValue("new log");
    const clear = wrapper!.findAll("button").slice(-1)[0]!;
    await clear.trigger("click");
    await clear.trigger("click");
    await flushPromises();
    expect(api.clearLog).toHaveBeenCalledTimes(1);
    expect(api.getLogs).toHaveBeenCalledTimes(2);
    expect(wrapper!.text()).toContain("new log");
    expect(store.state.busy).toBe(false);
    let completed = false;
    void store.runSerial(async () => { completed = true; });
    await flushPromises();
    expect(completed).toBe(true);
  });

  it("首次读取失败后仍可重试", async () => {
    api.getLogs.mockRejectedValueOnce(new Error("read failed"));
    await openLog();
    expect(wrapper!.text()).toContain("read failed");
    const retry = wrapper!.find("button");
    expect(retry.exists()).toBe(true);
    await retry.trigger("click");
    await flushPromises();
    expect(wrapper!.text()).toContain("old log");
    expect(wrapper!.text()).not.toContain("read failed");
  });

  it("清理后的读取失败不锁住 busy，保留重试", async () => {
    const store = await openLog();
    api.getLogs.mockRejectedValueOnce(new Error("refresh failed"));
    const clear = wrapper!.findAll("button").slice(-1)[0]!;
    await clear.trigger("click");
    await clear.trigger("click");
    await flushPromises();
    expect(store.state.busy).toBe(false);
    expect(wrapper!.text()).toContain("refresh failed");
    await wrapper!.find("button").trigger("click");
    await flushPromises();
    expect(wrapper!.text()).toContain("old log");
  });

  it("卸载时清除待确认计时器", async () => {
    vi.useFakeTimers();
    await openLog();
    await wrapper!.findAll("button").slice(-1)[0]!.trigger("click");
    expect(vi.getTimerCount()).toBe(1);
    wrapper!.unmount();
    wrapper = undefined;
    expect(vi.getTimerCount()).toBe(0);
  });
});
