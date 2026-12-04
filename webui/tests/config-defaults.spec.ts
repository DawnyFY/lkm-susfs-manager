// SPDX-License-Identifier: GPL-3.0-only
// 审计发现的两处真实缺陷（本轮修复）：
//  1) 缺键回退空串 → isOn("")===false → 保存时把默认开启的开关写成 0；
//  2) getIni 不剥行内注释，与后端 cfg_get 读同一行得不同结果。
import { describe, expect, it } from "vitest";
import { configDefault, getIni, setIni, BOOL_DEFAULT_ON } from "../src/ini";

describe("config 缺键默认值", () => {
  it("默认开启的键回退 1，与 config.ini.default 一致", () => {
    for (const key of ["auto_load", "hide_sus_mnts", "skip_detection_paths"]) {
      expect(configDefault(key), key).toBe("1");
    }
  });

  it("默认关闭的键回退 0", () => {
    for (const key of ["avc_spoof", "kernel_bl_hide", "prop_spoof", "use_fork_lkm", "susfs_log", "auto_try_umount", "hide_ksu_loop", "fake_cmdline", "spoof_uname"]) {
      expect(configDefault(key), key).toBe("0");
    }
  });

  it("文本键回退空串", () => {
    for (const key of ["manager_name", "fake_cmdline_value", "force_kmi", "spoof_uname_release", "spoof_uname_version"]) {
      expect(configDefault(key), key).toBe("");
    }
  });

  it("默认开启集合只含已知键（防止误加导致写 1）", () => {
    expect([...BOOL_DEFAULT_ON].sort()).toEqual(["auto_load", "hide_sus_mnts", "skip_detection_paths"]);
  });
});

describe("等号两边带空格（手改过的配置）", () => {
  it("手写 use_fork_lkm = 1 时 getIni 能否读到", () => {
    // 记录当前行为：读不到就会 fallback 成默认值，界面显示「关」，用户看到的就是开关自己关掉
    expect(getIni("use_fork_lkm = 1\n", "use_fork_lkm")).toBe("1");
  });

  it("setIni 会把带空格的行就地替换，而不是追加重复键", () => {
    const out = setIni("use_fork_lkm = 0\n", "use_fork_lkm", "1");
    expect(out.match(/use_fork_lkm/g)?.length).toBe(1);
    expect(getIni(out, "use_fork_lkm")).toBe("1");
  });
});

describe("getIni 行内注释", () => {
  it("剥掉「空白 + #」之后的内容，与后端 cfg_get 一致", () => {
    expect(getIni("auto_load=1 # off\n", "auto_load")).toBe("1");
    expect(getIni("auto_load=1\t# off\n", "auto_load")).toBe("1");
  });

  it("值本身以 # 开头时保留（uname 版本串）", () => {
    expect(getIni("spoof_uname_version=#1 SMP PREEMPT\n", "spoof_uname_version")).toBe("#1 SMP PREEMPT");
  });

  it("缺键返回 fallback", () => {
    expect(getIni("auto_load=1\n", "hide_sus_mnts", "1")).toBe("1");
  });
});
