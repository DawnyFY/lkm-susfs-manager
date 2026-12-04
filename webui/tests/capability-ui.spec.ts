// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount, type VueWrapper } from "@vue/test-utils";
import ConfigTab from "../src/components/ConfigTab.vue";
import StatusTab from "../src/components/StatusTab.vue";
import * as api from "../src/api";
import { state, clearBanner } from "../src/store";
import { locale, t } from "../src/i18n";

vi.mock("../src/api", async (original) => ({
  ...await original<typeof import("../src/api")>(),
  getBundle: vi.fn(), saveBundle: vi.fn(), saveBundleAndApply: vi.fn(), getStatus: vi.fn(),
  getAnnouncement: vi.fn(), resumeAutoload: vi.fn(), getDiagnostic: vi.fn(),
  loadAndApply: vi.fn(), applyRules: vi.fn(),
}));
const rules = { sus_path: "/keep", sus_path_loop: "", hide_modules: "", skip_hide: "", sus_mount: "", try_umount: "", sus_map: "" };
const wrappers: VueWrapper[] = [];
function render(component: typeof ConfigTab | typeof StatusTab) {
  const wrapper = mount(component, { attachTo: document.body });
  wrappers.push(wrapper);
  return wrapper;
}
async function clickText(wrapper: VueWrapper, key: string) {
  const button = wrapper.findAll("button").find(button => button.text() === t(key));
  expect(button, key).toBeTruthy();
  await button!.trigger("click");
  await flushPromises();
}
beforeEach(() => {
  vi.clearAllMocks();
  locale.value = "en-US";
  state.status = {};
  state.busy = false;
  clearBanner();
  vi.mocked(api.getBundle).mockResolvedValue({ config: "# retained\nunknown_option=keep\nanonymous_stats=0\n", rules });
  vi.mocked(api.saveBundle).mockResolvedValue("ok");
  vi.mocked(api.saveBundleAndApply).mockResolvedValue({ code: 0, stdout: "saved\nrules=16\napply_result=success\napply_code=0", stderr: "" });
  vi.mocked(api.getStatus).mockResolvedValue({});
  vi.mocked(api.getAnnouncement).mockResolvedValue({ summary: "", items: [] });
  vi.mocked(api.resumeAutoload).mockResolvedValue({ code: 0, stdout: "ok", stderr: "" });
  vi.mocked(api.getDiagnostic).mockResolvedValue({ code: 0, stdout: "diagnostic output", stderr: "" });
});
afterEach(() => { wrappers.splice(0).forEach(wrapper => wrapper.unmount()); clearBanner(); document.body.innerHTML = ""; });

describe("config capability controls", () => {
  it("defaults off, saves independently and preserves unknown keys, comments and rules", async () => {
    const wrapper = render(ConfigTab); await flushPromises();
    for (const key of ["use_fork_lkm", "kernel_bl_hide", "susfs_log"]) expect((wrapper.get('[data-testid="' + key + '"]').element as HTMLInputElement).checked).toBe(false);
    expect((wrapper.get("#watchdog-minutes").element as HTMLInputElement).value).toBe("0");
    await wrapper.get('[data-testid="kernel_bl_hide"]').setValue(true);
    expect((wrapper.get('[data-testid="use_fork_lkm"]').element as HTMLInputElement).checked).toBe(false);
    await wrapper.get('[data-testid="susfs_log"]').setValue(true);
    await wrapper.get("#watchdog-minutes").setValue("12");
    await wrapper.get("#manager-name").setValue("KernelSU-Next");
    await clickText(wrapper, "common.save");
    const [config, savedRules] = vi.mocked(api.saveBundleAndApply).mock.calls[0]!;
    for (const line of ["kernel_bl_hide=1", "use_fork_lkm=0", "susfs_log=1", "watchdog_minutes=12", "manager_name=KernelSU-Next", "unknown_option=keep", "anonymous_stats=0", "# retained"]) expect(config).toContain(line);
    expect(savedRules).toEqual(rules);
    expect(api.loadAndApply).not.toHaveBeenCalled(); expect(api.applyRules).not.toHaveBeenCalled();
  });
  it("loads all configured fields and saves fork off without changing BL", async () => {
    vi.mocked(api.getBundle).mockResolvedValue({ config: "use_fork_lkm=1\nkernel_bl_hide=1\nsusfs_log=1\nwatchdog_minutes=5\nmanager_name=Next\n", rules });
    const wrapper = render(ConfigTab); await flushPromises();
    for (const key of ["use_fork_lkm", "kernel_bl_hide", "susfs_log"]) expect((wrapper.get('[data-testid="' + key + '"]').element as HTMLInputElement).checked).toBe(true);
    expect((wrapper.get("#watchdog-minutes").element as HTMLInputElement).value).toBe("5");
    expect((wrapper.get("#manager-name").element as HTMLInputElement).value).toBe("Next");
    await wrapper.get('[data-testid="use_fork_lkm"]').setValue(false);
    await clickText(wrapper, "common.save");
    expect(vi.mocked(api.saveBundleAndApply).mock.calls[0]![0]).toContain("use_fork_lkm=0");
    expect(vi.mocked(api.saveBundleAndApply).mock.calls[0]![0]).toContain("kernel_bl_hide=1");
  });
  it.each(["-1", "1.5", "abc", "", "9007199254740992"])("rejects invalid watchdog %s before writing", async value => {
    const wrapper = render(ConfigTab); await flushPromises();
    await wrapper.get("#watchdog-minutes").setValue(value);
    await clickText(wrapper, "common.save");
    expect(api.saveBundleAndApply).not.toHaveBeenCalled(); expect(state.banner.text).toContain(t("config.watchdog.invalid"));
  });
  it("preserves backend-valid display name punctuation", async () => {
    vi.mocked(api.getBundle).mockResolvedValue({ config: "manager_name=管理器:Next/v1\n", rules });
    const wrapper = render(ConfigTab); await flushPromises(); await clickText(wrapper, "common.save");
    expect(vi.mocked(api.saveBundleAndApply).mock.calls[0]![0]).toContain("manager_name=管理器:Next/v1");
  });
  it("rejects invalid display name and allows clearing an override", async () => {
    const wrapper = render(ConfigTab); await flushPromises();
    await wrapper.get("#manager-name").setValue("two words"); await clickText(wrapper, "common.save");
    expect(api.saveBundleAndApply).not.toHaveBeenCalled(); expect(state.banner.text).toContain(t("config.manager.invalid"));
    await wrapper.get("#manager-name").setValue(""); await clickText(wrapper, "common.save");
    expect(vi.mocked(api.saveBundleAndApply).mock.calls[0]![0]).toContain("manager_name=");
  });
});

describe("requested versus runtime status", () => {
  it.each(["official", "fork", "future", "builtin", ""])("renders requested source %s without inventing a source", async requested => {
    state.status = { lkm_source_requested: requested };
    const wrapper = render(StatusTab); await flushPromises();
    const expected = ["official", "fork"].includes(requested) ? t("status.source." + requested) : requested ? t("status.unknown_value", { value: requested }) : t("status.unknown");
    expect(wrapper.get('[data-testid="source-requested"]').text()).toBe(expected);
  });
  it.each(["0", "1", "future", ""])("renders BL request %s independently of runtime", async requested => {
    state.status = { kernel_bl_hide_requested: requested, kernel_bl_hide_status: "enabled=0 unsupported=kretprobes" };
    const wrapper = render(StatusTab); await flushPromises();
    const expected = requested === "0" ? t("common.off") : requested === "1" ? t("common.on") : requested ? t("status.unknown_value", { value: requested }) : t("status.unknown");
    expect(wrapper.get('[data-testid="bl-requested"]').text()).toBe(expected);
  });
  it.each(["official", "fork", "builtin", "unknown", "none", "future", ""])("keeps actual source %s independent of fork request", async actual => {
    state.status = { lkm_source_requested: "fork", lkm_source: actual };
    const wrapper = render(StatusTab); await flushPromises();
    expect(wrapper.get('[data-testid="source-requested"]').text()).toBe(t("status.source.fork"));
    const expected = ["official", "fork", "builtin", "unknown", "none"].includes(actual) ? t("status.source." + actual) : actual ? t("status.unknown_value", { value: actual }) : t("status.unknown");
    expect(wrapper.get('[data-testid="source-actual"]').text()).toBe(expected);
    expect(api.resumeAutoload).not.toHaveBeenCalled(); expect(api.getDiagnostic).not.toHaveBeenCalled();
  });
  it.each(["unsupported", "enabled=0 unsupported=kretprobes", "enabled=1 cmdline=1 bootconfig=0 missed_cmdline=3 missed_bootconfig=0", "future-format", ""])("shows raw BL runtime %s without deriving success", async runtime => {
    state.status = { kernel_bl_hide_requested: "1", kernel_bl_hide_status: runtime };
    const wrapper = render(StatusTab); await flushPromises();
    expect(wrapper.get('[data-testid="bl-requested"]').text()).toBe(t("common.on"));
    expect(wrapper.get('[data-testid="bl-runtime"]').text()).toBe(runtime || t("status.unknown"));
  });
  it("handles missing requests, stale results and distinct failure counters", async () => {
    state.status = { apply_result: "stale:success", apply_fails: "2", fail_count: "7", abi_match: "unknown", effect_verified: "not_tested", crash_evidence: "foreign" };
    const wrapper = render(StatusTab); await flushPromises();
    expect(wrapper.get('[data-testid="source-requested"]').text()).toBe(t("status.unknown"));
    expect(wrapper.get('[data-testid="bl-requested"]').text()).toBe(t("status.unknown"));
    expect(wrapper.get('[data-testid="diag-apply_fails"]').text()).toBe("2");
    expect(wrapper.get('[data-testid="diag-fail_count"]').text()).toBe("7");
    expect(wrapper.get('[data-testid="diag-apply_result"]').text()).toContain("Stale");
    expect(wrapper.get('[data-testid="diag-effect_verified"]').text()).toBe(t("status.not_tested"));
    expect(wrapper.get('[data-testid="abnormal-summary"]').text()).toContain("foreign");
    expect(wrapper.get("details").attributes("open")).toBeUndefined();
  });
  it("does not mark a successful script execution as an abnormal result", async () => {
    state.status = { apply_result: "success", crash_evidence: "not_observed", fail_count: "0", apply_fails: "0" };
    const wrapper = render(StatusTab); await flushPromises();
    expect(wrapper.find('[data-testid="abnormal-summary"]').exists()).toBe(false);
  });
});

describe("explicit recovery and diagnostic actions", () => {
  it("requires confirmation, then resumes and refreshes", async () => {
    state.status = { auto_load: "1", autoload: "paused" };
    vi.mocked(api.getStatus).mockResolvedValue({ auto_load: "1", autoload: "ok" });
    const wrapper = render(StatusTab); await flushPromises();
    expect(wrapper.get('[data-testid="autoload-config"]').text()).toBe(t("common.on"));
    expect(wrapper.get('[data-testid="autoload-runtime"]').text()).toBe(t("status.paused"));
    await wrapper.get('[data-testid="resume-open"]').trigger("click"); await flushPromises();
    expect(api.resumeAutoload).not.toHaveBeenCalled();
    await clickText(wrapper, "common.cancel"); expect(api.resumeAutoload).not.toHaveBeenCalled();
    await wrapper.get('[data-testid="resume-open"]').trigger("click"); await flushPromises();
    await wrapper.get('[data-testid="resume-confirm"]').trigger("click"); await flushPromises();
    expect(api.resumeAutoload).toHaveBeenCalledTimes(1); expect(api.getStatus).toHaveBeenCalledTimes(1);
    expect(wrapper.find('[data-testid="resume-open"]').exists()).toBe(false); expect(state.banner.kind).toBe("ok");
  });
  it("keeps paused status and reports failed resume", async () => {
    state.status = { auto_load: "0", autoload: "paused" };
    vi.mocked(api.resumeAutoload).mockResolvedValue({ code: 1, stdout: "", stderr: "resume failed" });
    const wrapper = render(StatusTab); await flushPromises();
    await wrapper.get('[data-testid="resume-open"]').trigger("click"); await flushPromises();
    await wrapper.get('[data-testid="resume-confirm"]').trigger("click"); await flushPromises();
    expect(state.banner.text).toBe("resume failed"); expect(api.getStatus).not.toHaveBeenCalled();
    expect(wrapper.get('[data-testid="autoload-runtime"]').text()).toBe(t("status.paused"));
  });
  it("reports a resume transport exception without hiding paused state", async () => {
    state.status = { autoload: "paused" }; vi.mocked(api.resumeAutoload).mockRejectedValue(new Error("transport failed"));
    const wrapper = render(StatusTab); await flushPromises();
    await wrapper.get('[data-testid="resume-open"]').trigger("click"); await flushPromises();
    await wrapper.get('[data-testid="resume-confirm"]').trigger("click"); await flushPromises();
    expect(state.banner.text).toBe("transport failed"); expect(state.busy).toBe(false);
    expect(wrapper.get('[data-testid="autoload-runtime"]').text()).toBe(t("status.paused"));
  });
  it("reports refresh failure without a success banner", async () => {
    state.status = { autoload: "paused" }; vi.mocked(api.getStatus).mockRejectedValue(new Error("refresh failed"));
    const wrapper = render(StatusTab); await flushPromises();
    await wrapper.get('[data-testid="resume-open"]').trigger("click"); await flushPromises();
    await wrapper.get('[data-testid="resume-confirm"]').trigger("click"); await flushPromises();
    expect(state.banner.kind).toBe("err"); expect(state.banner.text).toBe("refresh failed");
  });
  it.each(["loadstatus", "doctor", "compat"] as const)("runs only selected diagnostic %s and shows raw errors", async command => {
    vi.mocked(api.getDiagnostic).mockResolvedValue({ code: 4, stdout: "partial data", stderr: "problem" });
    const wrapper = render(StatusTab); await flushPromises();
    expect(api.getDiagnostic).not.toHaveBeenCalled();
    await wrapper.get('[data-testid="diagnostic-' + command + '"]').trigger("click"); await flushPromises();
    expect(api.getDiagnostic).toHaveBeenCalledWith(command);
    expect(wrapper.text()).toContain("partial data"); expect(wrapper.text()).toContain("problem"); expect(wrapper.text()).toContain("Command exit code: 4");
  });
  it.each([[0, "ok"], [5, "info"], [1, "err"]] as const)("preserves load result %i in UI", async (code, kind) => {
    vi.mocked(api.loadAndApply).mockResolvedValue({ code, stdout: "", stderr: code === 1 ? "load failed" : "" });
    const wrapper = render(StatusTab); await flushPromises(); await clickText(wrapper, "status.load_apply");
    expect(api.loadAndApply).toHaveBeenCalledTimes(1); expect(api.applyRules).not.toHaveBeenCalled(); expect(state.banner.kind).toBe(kind);
    if (code === 1) expect(state.banner.text).toBe("load failed");
  });
});
