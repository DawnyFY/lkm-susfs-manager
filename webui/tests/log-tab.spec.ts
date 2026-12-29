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

  it("支持分区切换、仅告警/错误筛选与关键词搜索", async () => {
    api.getLogs.mockResolvedValue([
      "===== load.log =====",
      "=== SUSFS 管理器 load 2026-12-29 12:00:00 ===",
      "[!] insmod failed rc=8",
      "===== apply.log =====",
      "[+] sus_path /data/adb",
      "[=] sus_path: 已有 3 条规则保持不变",
      "===== crash =====",
      "无崩溃记录",
      "===== stats.log =====",
      "[2026-12-29 12:00:02] stats: reported version_code=27",
    ].join("\n"));
    await openLog();
    expect(wrapper!.find('[data-testid="log-tab-load"]').exists()).toBe(true);
    expect(wrapper!.find('[data-testid="log-tab-crash"]').exists()).toBe(true);

    // 切到 apply 段
    await wrapper!.find('[data-testid="log-tab-apply"]').trigger("click");
    expect(wrapper!.find('[data-testid="log-view"]').text()).toContain("sus_path /data/adb");
    expect(wrapper!.find('[data-testid="log-view"]').text()).not.toContain("insmod failed");

    // 切回 all 并开「告警/错误」筛选
    await wrapper!.find('[data-testid="log-tab-all"]').trigger("click");
    await wrapper!.find('[data-testid="log-level-issues"]').trigger("click");
    expect(wrapper!.find('[data-testid="log-view"]').text()).toContain("insmod failed");
    expect(wrapper!.find('[data-testid="log-view"]').text()).not.toContain("已有 3 条规则");

    // 切回全部级别并关键词搜索
    await wrapper!.find('[data-testid="log-level-all"]').trigger("click");
    await wrapper!.find('[data-testid="log-search"]').setValue("version_code=27");
    expect(wrapper!.find('[data-testid="log-view"]').text()).toContain("version_code=27");
    expect(wrapper!.find('[data-testid="log-view"]').text()).not.toContain("insmod failed");
  });
});
