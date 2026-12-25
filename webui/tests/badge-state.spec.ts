// SPDX-License-Identifier: GPL-3.0-only
// 顶部状态徽章：文案/颜色必须与真实状态一致。
// 曾经只要 susfs_kernel 在就写「运行中」，于是 apply_result=failed（红点）或
// autoload=paused（守卫暂停自动加载）时，界面一边标红一边说一切正常。
// 判定逻辑在 store.pillKind()（唯一实现），App.vue 只做映射。
import { beforeEach, describe, expect, it } from "vitest";
import { pillKind, state } from "../src/store";

describe("状态徽章", () => {
  beforeEach(() => {
    state.loaded = false;
    state.status = {};
  });

  it("未加载时是 detecting", () => {
    expect(pillKind()).toBe("detecting");
  });

  it("SUSFS 未就绪或 LKM 未加载时是 off；内置 SUSFS 不误判为 off", () => {
    state.loaded = true;
    state.status = { susfs_kernel: "none" };
    expect(pillKind()).toBe("off");
    state.status = { susfs_kernel: "lkm", lkm_present: "0" };
    expect(pillKind()).toBe("off");
    state.status = { susfs_kernel: "builtin", lkm_present: "0", integrity: "ok", apply_result: "success", autoload: "ok" };
    expect(pillKind()).toBe("running");
  });

  it("完整性异常优先于应用失败", () => {
    state.loaded = true;
    state.status = { susfs_kernel: "lkm", lkm_present: "1", integrity: "bad", apply_result: "failed" };
    expect(pillKind()).toBe("integrity_bad");
  });

  it("应用失败不能显示运行中", () => {
    state.loaded = true;
    state.status = { susfs_kernel: "lkm", lkm_present: "1", apply_result: "failed" };
    expect(pillKind()).toBe("apply_failed");
  });

  it("守卫暂停自动加载不能显示运行中", () => {
    state.loaded = true;
    state.status = { susfs_kernel: "lkm", lkm_present: "1", autoload: "paused" };
    expect(pillKind()).toBe("paused");
  });

  it("正常时是 running", () => {
    state.loaded = true;
    state.status = { susfs_kernel: "lkm", lkm_present: "1", integrity: "ok", apply_result: "success", autoload: "ok" };
    expect(pillKind()).toBe("running");
  });
});
