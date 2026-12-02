import { beforeEach, describe, expect, it, vi } from "vitest";
import { applyKernelSwitches, getDiagnostic, getPropSpoofBundle, getPropTargets, loadAndApply, resumeAutoload, setPropTargets, type DiagnosticCommand } from "../src/api";
import { CTL, b64Encode, exec, execCode } from "../src/bridge";
vi.mock("../src/bridge", async original => ({
  ...await original<typeof import("../src/bridge")>(),
  execCode: vi.fn(),
  exec: vi.fn(),
}));
beforeEach(() => vi.clearAllMocks());
describe("capability command contracts", () => {
  it.each([0, 5, 1, 127])("load invokes exactly one backend command and preserves exit %i", async code => {
    const result = { code, stdout: "output", stderr: "detail" };
    vi.mocked(execCode).mockResolvedValue(result);
    expect(await loadAndApply()).toEqual(result);
    expect(execCode).toHaveBeenCalledTimes(1);
    expect(execCode).toHaveBeenCalledWith(CTL + " load");
  });
  it("propagates bridge failure without issuing apply", async () => {
    vi.mocked(execCode).mockRejectedValue(new Error("bridge failure"));
    await expect(loadAndApply()).rejects.toThrow("bridge failure");
    expect(execCode).toHaveBeenCalledTimes(1);
  });
  it("uses only the resume command", async () => {
    vi.mocked(execCode).mockResolvedValue({ code: 0, stdout: "", stderr: "" });
    await resumeAutoload(); expect(execCode).toHaveBeenCalledTimes(1); expect(execCode).toHaveBeenCalledWith(CTL + " resume_autoload");
  });
  it.each(["loadstatus", "doctor", "compat"] as const)("allows fixed diagnostic %s", async command => {
    vi.mocked(execCode).mockResolvedValue({ code: 2, stdout: "partial", stderr: "failure" });
    expect(await getDiagnostic(command)).toEqual({ code: 2, stdout: "partial", stderr: "failure" });
    expect(execCode).toHaveBeenCalledTimes(1); expect(execCode).toHaveBeenCalledWith(CTL + " " + command);
  });
  it.each(["load", "status;load", "", "enable"])("rejects nonallowlisted diagnostic %s at runtime", async command => {
    await expect(getDiagnostic(command as DiagnosticCommand)).rejects.toThrow("Unknown diagnostic command");
    expect(execCode).not.toHaveBeenCalled();
  });
});

describe("property rewrite commands", () => {
  it("parses the bundle key/value output", async () => {
    vi.mocked(exec).mockResolvedValue("requested=1\nsupported=1\nrecords=12\ntargets_present=1\n");
    expect(await getPropSpoofBundle()).toEqual({ requested: "1", supported: "1", records: "12", targets_present: "1" });
    expect(exec).toHaveBeenCalledWith(CTL + " prop_spoof_bundle");
  });
  it("falls back to zeros when a field is missing", async () => {
    vi.mocked(exec).mockResolvedValue("requested=1\n");
    expect(await getPropSpoofBundle()).toEqual({ requested: "1", supported: "0", records: "0", targets_present: "0" });
  });
  it("returns the target file verbatim", async () => {
    vi.mocked(exec).mockResolvedValue("# comment\nflash.locked = 1\n");
    expect(await getPropTargets()).toBe("# comment\nflash.locked = 1\n");
    expect(exec).toHaveBeenCalledWith(CTL + " prop_targets_get");
  });
  it("sends the target file base64-encoded, never raw", async () => {
    vi.mocked(execCode).mockResolvedValue({ code: 0, stdout: "ok records=3", stderr: "" });
    const text = "flash.locked = 1\nverifiedbootstate = green\n";
    expect((await setPropTargets(text)).code).toBe(0);
    expect(execCode).toHaveBeenCalledTimes(1);
    expect(execCode).toHaveBeenCalledWith(CTL + " prop_targets_set '" + b64Encode(text) + "'");
    expect(vi.mocked(execCode).mock.calls[0][0]).not.toContain("flash.locked");
  });
});

describe("kernel switch apply", () => {
  it("uses the switches-only command, never a full apply", async () => {
    vi.mocked(execCode).mockResolvedValue({ code: 0, stdout: "kernel_bl_hide=1 prop_spoof=1\n", stderr: "" });
    const r = await applyKernelSwitches();
    expect(r.code).toBe(0);
    expect(execCode).toHaveBeenCalledTimes(1);
    expect(execCode).toHaveBeenCalledWith(CTL + " switches_apply");
  });
  it("surfaces unsupported switches as a non-zero result", async () => {
    vi.mocked(execCode).mockResolvedValue({ code: 1, stdout: "kernel_bl_hide=1\nunsupported: kernel_bl_hide=unsupported\n", stderr: "" });
    expect((await applyKernelSwitches()).code).toBe(1);
  });
});
