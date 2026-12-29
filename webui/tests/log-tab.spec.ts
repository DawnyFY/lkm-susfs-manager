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

  it("健康冷启动日志不误报红色错误，真实失败仍计入告警/错误", async () => {
    api.getLogs.mockResolvedValue([
      "===== load.log =====",
      "=== [2026-12-29 18:14:00] 版本 1.3.4 -> 1.3.5：清理旧暂停/失败状态 ===",
      "=== SUSFS 管理器 load 2026-12-29 18:14:01 [v1.3.5 | boot=2b74753d | boot] ===",
      "[i] 注意：内核里已有相关模块：kernelsu(4)",
      "    若这些是别的模块加载的，本次加载可能失败（EEXIST/EBUSY）；失败时会打印共存诊断",
      "[i] 上次启动有内核崩溃（foo），调用栈里没有本模块，不暂停自动加载",
      "=== load ok ===",
      "===== apply.log =====",
      "[i] 已移除本模块上次写入的规则: 成功 23 条，失败 0 条",
      "[i] 汇总: 规则=23 新增=19 已有=0 缺失=0 失败=0 不支持=0 耗时=1.20s",
      "=== apply ok ===",
    ].join("\n"));
    await openLog();
    expect(wrapper!.find('[data-testid="log-level-issues"]').text()).toContain("(0)");
    expect(wrapper!.findAll(".log-err")).toHaveLength(0);

    // 真实失败仍须标记为 issue
    api.getLogs.mockResolvedValue([
      "===== apply.log =====",
      "[!] 规则部分失败",
      "[=] sus_path /data/test (失败)",
      "[i] 汇总: 规则=23 新增=19 已有=0 缺失=0 失败=2 不支持=0 耗时=1.20s",
      "=== apply done with warnings ===",
    ].join("\n"));
    await wrapper!.findAll("button").find((b) => b.text().includes("刷新"))!.trigger("click");
    await flushPromises();
    expect(wrapper!.find('[data-testid="log-level-issues"]').text()).toContain("(4)");
    expect(wrapper!.findAll(".log-err")).toHaveLength(3);
  });
});
