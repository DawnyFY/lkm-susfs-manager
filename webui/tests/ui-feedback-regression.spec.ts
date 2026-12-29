// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises, mount, type VueWrapper } from "@vue/test-utils";
import Wizard from "../src/components/Wizard.vue";
import PidTab from "../src/components/PidTab.vue";
import * as api from "../src/api";
import * as store from "../src/store";
import { locale, t } from "../src/i18n";

vi.mock("../src/api", () => ({
  getBundle: vi.fn(), listKmis: vi.fn(), presetPaths: vi.fn(),
  saveBundle: vi.fn(), setStats: vi.fn(), getStatus: vi.fn(), applyRules: vi.fn(),
  getPidBundle: vi.fn(), pgSave: vi.fn(), pgReload: vi.fn(),
}));
const rules = { sus_path: "", sus_path_loop: "", hide_modules: "", skip_hide: "", sus_mount: "", try_umount: "", sus_map: "" };
const wrappers: VueWrapper[] = [];
function render(component: typeof Wizard | typeof PidTab) {
  const wrapper = mount(component);
  wrappers.push(wrapper);
  return wrapper;
}
function button(wrapper: VueWrapper, key: string) {
  const found = wrapper.findAll("button").find(item => item.text() === t(key));
  expect(found, key).toBeTruthy();
  return found!;
}
async function wizardAtSave() {
  const wrapper = render(Wizard);
  await flushPromises();
  for (let step = 0; step < 3; step++) await button(wrapper, "wizard.next").trigger("click");
  return wrapper;
}
function deferred<T>() {
  let resolve!: (value: T) => void;
  let reject!: (reason: Error) => void;
  const promise = new Promise<T>((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
}

beforeEach(() => {
  vi.resetAllMocks();
  locale.value = "en-US";
  store.state.status = {};
  store.state.busy = false;
  store.clearBanner();
  vi.mocked(api.getBundle).mockResolvedValue({ config: "", rules });
  vi.mocked(api.listKmis).mockResolvedValue([]);
  vi.mocked(api.presetPaths).mockResolvedValue([]);
  vi.mocked(api.saveBundle).mockResolvedValue("saved");
  vi.mocked(api.setStats).mockResolvedValue("ok");
  vi.mocked(api.getStatus).mockResolvedValue({});
  // 向导的「应用并完成」现在真的会下发规则：不给默认值就会在 r.code 处抛错
  vi.mocked(api.applyRules).mockResolvedValue({ code: 0, stdout: "", stderr: "" });
  vi.mocked(api.getPidBundle).mockResolvedValue({ conf: "enabled=0", status: { pid_guard_result: "ok" } });
  vi.mocked(api.pgSave).mockResolvedValue("saved");
  vi.mocked(api.pgReload).mockResolvedValue({ code: 0, stdout: "", stderr: "" });
});
afterEach(() => {
  wrappers.splice(0).forEach(wrapper => wrapper.unmount());
  store.clearBanner();
  vi.restoreAllMocks();
});

describe("Wizard submit feedback", () => {
  it.each(["wizard.apply", "wizard.reapply"])("disables %s while pending and ignores same-tick double submission", async key => {
    const wrapper = await wizardAtSave();
    if (key === "wizard.reapply") {
      await button(wrapper, "wizard.apply").trigger("click");
      await flushPromises();
    }
    vi.mocked(api.saveBundle).mockClear();
    const pending = deferred<string>();
    vi.mocked(api.saveBundle).mockReturnValue(pending.promise);
    const submit = button(wrapper, key);
    await Promise.all([submit.trigger("click"), submit.trigger("click")]);
    await flushPromises();
    const disabled = (submit.element as HTMLButtonElement).disabled;
    const calls = vi.mocked(api.saveBundle).mock.calls.length;
    const allActionsDisabled = wrapper.findAll(".wizard-actions button").every(item => (item.element as HTMLButtonElement).disabled);
    pending.resolve("saved");
    await flushPromises();
    expect.soft(disabled).toBe(true);
    expect.soft(allActionsDisabled).toBe(true);
    expect(calls).toBe(1);
    expect((button(wrapper, "wizard.reapply").element as HTMLButtonElement).disabled).toBe(false);
    expect(store.state.busy).toBe(false);
  });

  it("unlocks after rejected save and clears the error on successful retry", async () => {
    const wrapper = await wizardAtSave();
    const banner = vi.spyOn(store, "setBanner");
    const pending = deferred<string>();
    vi.mocked(api.saveBundle).mockReturnValueOnce(pending.promise);
    await button(wrapper, "wizard.apply").trigger("click");
    pending.reject(new Error("save unavailable"));
    await flushPromises();
    expect(wrapper.get(".warn").text()).toBe("save unavailable");
    expect(store.state.banner.kind).toBe("err");
    expect(banner.mock.calls.some(([kind]) => kind === "ok")).toBe(false);
    expect((button(wrapper, "wizard.apply").element as HTMLButtonElement).disabled).toBe(false);
    expect(store.state.busy).toBe(false);
    expect(api.setStats).not.toHaveBeenCalled();
    await button(wrapper, "wizard.apply").trigger("click");
    await flushPromises();
    expect(api.saveBundle).toHaveBeenCalledTimes(2);
    expect(wrapper.find(".warn").exists()).toBe(false);
    expect(store.state.banner.kind).toBe("ok");
  });
});

describe("PID reload feedback", () => {
  it.each([
    { code: 7, stdout: "stdout detail", stderr: "reload failed", detail: "reload failed" },
    { code: 3, stdout: "stdout detail", stderr: "", detail: "stdout detail" },
    { code: 9, stdout: "", stderr: "", detail: "" },
  ])("reports nonzero reload code $code without success", async ({ detail, ...result }) => {
    const wrapper = render(PidTab);
    await flushPromises();
    const banner = vi.spyOn(store, "setBanner");
    vi.mocked(api.pgReload).mockResolvedValue(result);
    await button(wrapper, "common.save").trigger("click");
    await flushPromises();
    expect(api.pgReload).toHaveBeenCalledTimes(1);
    expect(store.state.banner.kind).toBe("err");
    expect(store.state.banner.text).toContain(detail || t("status.command_failed", { code: result.code }));
    expect(banner.mock.calls.some(([kind]) => kind === "ok")).toBe(false);
    expect(api.getPidBundle).toHaveBeenCalledTimes(2);
    expect(store.state.busy).toBe(false);
    expect((button(wrapper, "common.save").element as HTMLButtonElement).disabled).toBe(false);
  });

  it.each(["0", "1"])("preserves successful reload feedback for enabled=%s", async enabled => {
    const conf = enabled === "1" ? "enabled=1\ntarget_uids=99000-99999" : "enabled=0";
    vi.mocked(api.getPidBundle).mockResolvedValue({ conf, status: { pid_guard_result: enabled === "1" ? "ok" : "unloaded" } });
    const wrapper = render(PidTab);
    await flushPromises();
    await button(wrapper, "common.save").trigger("click");
    await flushPromises();
    expect(store.state.banner).toEqual({ kind: "ok", text: t(enabled === "1" ? "msg.pg_on" : "msg.pg_off") });
    expect(api.getPidBundle).toHaveBeenCalledTimes(2);
  });

  it("does not report save failure when post-reload status refresh throws", async () => {
    vi.mocked(api.getPidBundle)
      .mockResolvedValueOnce({ conf: "enabled=1\ntarget_uids=99000-99999", status: { pid_guard_result: "paused" } })
      .mockRejectedValueOnce(new Error("refresh timeout"));
    vi.mocked(api.pgReload).mockResolvedValue({ code: 0, stdout: "pid_guard_result=ok\n", stderr: "" });
    const wrapper = render(PidTab);
    await flushPromises();
    await button(wrapper, "common.save").trigger("click");
    await flushPromises();
    expect(store.state.banner).toEqual({ kind: "ok", text: t("msg.pg_on") });
    expect(api.getPidBundle).toHaveBeenCalledTimes(2);
    expect(store.state.busy).toBe(false);
  });
});
