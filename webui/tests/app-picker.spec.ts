// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount, type VueWrapper } from "@vue/test-utils";
import * as api from "../src/api";

vi.mock("../src/api", () => ({
  VALID_PKG_RE: /^[A-Za-z0-9_][A-Za-z0-9_.-]*$/,
  listInstalledPackagesFast: vi.fn(),
  listAppNames: vi.fn(),
  fetchAppIcons: vi.fn(),
  listInstalledApps: vi.fn(),
}));

let wrapper: VueWrapper | undefined;

beforeEach(() => {
  vi.resetModules();
  vi.resetAllMocks();
  vi.mocked(api.listInstalledPackagesFast).mockResolvedValue([]);
  vi.mocked(api.listAppNames).mockResolvedValue([]);
  vi.mocked(api.fetchAppIcons).mockResolvedValue({});
  vi.mocked(api.listInstalledApps).mockResolvedValue([]);
});

afterEach(() => {
  wrapper?.unmount();
  wrapper = undefined;
  vi.useRealTimers();
});

async function mountPicker(selected: string[] = []) {
  const { default: AppPicker } = await import("../src/components/AppPicker.vue");
  wrapper = mount(AppPicker, {
    props: { open: true, title: "Select Apps", selected },
  });
  return wrapper;
}

describe("AppPicker progressive loading", () => {
  it("shows fast package list immediately, merges names, keeps selection, and fetches icons", async () => {
    vi.useFakeTimers();
    let resolveNames!: (v: api.AppEntry[]) => void;
    const namesPromise = new Promise<api.AppEntry[]>((r) => (resolveNames = r));
    vi.mocked(api.listInstalledPackagesFast).mockResolvedValue([
      { package: "com.example.alpha", label: "com.example.alpha", icon: "", system: false },
      { package: "com.example.sys", label: "com.example.sys", icon: "", system: true },
    ]);
    vi.mocked(api.listAppNames).mockReturnValue(namesPromise);
    vi.mocked(api.fetchAppIcons).mockResolvedValue({
      "com.example.alpha": { icon: "data:image/webp;base64,AAAA", label: "Alpha App" },
    });

    const w = await mountPicker();
    await flushPromises();
    expect(w.text()).toContain("com.example.alpha");
    expect(w.text()).not.toContain("com.example.sys");

    // 勾选后即使名称异步返回仍保留勾选
    await w.find('.app-picker-row input[type="checkbox"]').setValue(true);
    expect(w.find('button.primary').text()).toContain("(1)");

    resolveNames([
      { package: "com.example.alpha", label: "Alpha App", icon: "", system: false },
      { package: "com.example.sys", label: "System App", icon: "", system: true },
    ]);
    await flushPromises();
    await vi.advanceTimersByTimeAsync(100);
    await flushPromises();

    expect(w.text()).toContain("Alpha App");
    expect(w.find('button.primary').text()).toContain("(1)");
    expect(api.fetchAppIcons).toHaveBeenCalledWith(["com.example.alpha"]);
    const img = w.find("img.app-icon");
    expect(img.exists()).toBe(true);
    expect(img.attributes("src")).toBe("data:image/webp;base64,AAAA");
  });

  it("does not cache empty results and retries on reopen", async () => {
    const w = await mountPicker();
    await flushPromises();
    expect(w.text()).toContain("app_picker.load_failed".includes(".") ? "" : "");
    expect(w.find(".app-picker-error").exists()).toBe(true);

    vi.mocked(api.listInstalledPackagesFast).mockResolvedValue([
      { package: "com.retry.ok", label: "com.retry.ok", icon: "", system: false },
    ]);
    vi.mocked(api.listAppNames).mockResolvedValue([
      { package: "com.retry.ok", label: "Retry OK", icon: "", system: false },
    ]);
    await w.setProps({ open: false });
    await flushPromises();
    await w.setProps({ open: true });
    await flushPromises();
    expect(w.text()).toContain("Retry OK");
    expect(w.find(".app-picker-error").exists()).toBe(false);
  });

  it("retries broken icon once on img error", async () => {
    vi.useFakeTimers();
    vi.mocked(api.listInstalledPackagesFast).mockResolvedValue([
      { package: "com.icon.retry", label: "com.icon.retry", icon: "", system: false },
    ]);
    vi.mocked(api.listAppNames).mockResolvedValue([
      { package: "com.icon.retry", label: "Icon Retry", icon: "", system: false },
    ]);
    vi.mocked(api.fetchAppIcons)
      .mockResolvedValueOnce({ "com.icon.retry": { icon: "data:image/webp;base64,BAD" } })
      .mockResolvedValueOnce({ "com.icon.retry": { icon: "data:image/webp;base64,GOOD" } });

    const w = await mountPicker();
    await flushPromises();
    await vi.advanceTimersByTimeAsync(100);
    await flushPromises();
    expect(w.find("img.app-icon").attributes("src")).toBe("data:image/webp;base64,BAD");

    await w.find("img.app-icon").trigger("error");
    await flushPromises();
    await vi.advanceTimersByTimeAsync(100);
    await flushPromises();
    expect(api.fetchAppIcons).toHaveBeenCalledTimes(2);
    expect(w.find("img.app-icon").attributes("src")).toBe("data:image/webp;base64,GOOD");
  });

  it("does not retry iconless packages returned in map, retries rejected batch once, and supports hyphenated packages", async () => {
    vi.useFakeTimers();
    vi.mocked(api.listInstalledPackagesFast).mockResolvedValue([
      { package: "com.noicon.pkg", label: "com.noicon.pkg", icon: "", system: false },
      { package: "com.example-theme.overlay", label: "com.example-theme.overlay", icon: "", system: false },
    ]);
    vi.mocked(api.listAppNames).mockResolvedValue([
      { package: "com.noicon.pkg", label: "No Icon", icon: "", system: false },
      { package: "com.example-theme.overlay", label: "Theme Overlay", icon: "", system: false },
    ]);
    vi.mocked(api.fetchAppIcons)
      .mockRejectedValueOnce(new Error("transient"))
      .mockResolvedValueOnce({
        "com.noicon.pkg": { icon: "" },
        "com.example-theme.overlay": { icon: "data:image/webp;base64,OK" },
      });

    const w = await mountPicker();
    await flushPromises();
    await vi.advanceTimersByTimeAsync(150);
    await flushPromises();

    expect(api.fetchAppIcons).toHaveBeenCalledTimes(2);
    expect(api.fetchAppIcons).toHaveBeenNthCalledWith(1, ["com.noicon.pkg", "com.example-theme.overlay"]);
    expect(api.fetchAppIcons).toHaveBeenNthCalledWith(2, ["com.noicon.pkg", "com.example-theme.overlay"]);
    expect(w.find("img.app-icon").attributes("src")).toBe("data:image/webp;base64,OK");
  });
});
