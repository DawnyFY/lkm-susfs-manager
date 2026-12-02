import { describe, expect, it } from "vitest";
import { parseBundle, RULE_ORDER } from "../src/api";

const b64 = (s: string) => {
  const bytes = new TextEncoder().encode(s);
  let bin = "";
  bytes.forEach((b) => (bin += String.fromCharCode(b)));
  return btoa(bin);
};
const NL = String.fromCharCode(10);

describe("get_bundle 解析", () => {
  it("按 name:b64 解析出 config 与 7 个规则文件", () => {
    const raw = [
      "config:" + b64("auto_load=1" + NL),
      "sus_path:" + b64("/data/adb" + NL),
      "sus_path_loop:",
      "hide_modules:" + b64("kernelsu" + NL),
      "skip_hide:",
      "sus_mount:",
      "try_umount:",
      "sus_map:" + b64("/x/y" + NL),
    ].join(NL);
    const { config, rules } = parseBundle(raw);
    expect(config).toBe("auto_load=1" + NL);
    expect(rules.sus_path).toBe("/data/adb" + NL);
    expect(rules.hide_modules).toBe("kernelsu" + NL);
    expect(rules.sus_map).toBe("/x/y" + NL);
    expect(rules.sus_mount).toBe("");
  });

  const names = ["config", ...RULE_ORDER];
  const emptyBundle = names.map(name => name + ":").join(NL);

  it("完整的空段（包括 config）合法，兼容 CRLF 与末尾换行", () => {
    const { config, rules } = parseBundle(emptyBundle.split(NL).join("\r\n") + "\r\n");
    expect(config).toBe("");
    expect(Object.values(rules).every(value => value === "")).toBe(true);
  });

  it.each(names)("缺少 %s 段时失败", name => {
    const raw = names.filter(key => key !== name).map(key => key + ":").join(NL);
    expect(() => parseBundle(raw)).toThrow(/bundle/i);
  });

  it.each(names)("重复 %s 段时失败，即使两段内容相同", name => {
    expect(() => parseBundle(emptyBundle + NL + name + ":")).toThrow(/bundle/i);
  });

  it.each(["!!!notbase64", "YQ", "YQ=", "YQ===", "YR==", "Y Q==", "/w==", "wyg="])("损坏编码 %s 不回填空配置", encoded => {
    expect(() => parseBundle(emptyBundle.replace("config:", "config:" + encoded))).toThrow(/bundle/i);
  });

  it("合法 UTF-8 配置原样保留", () => {
    const value = "manager_name=管理器\n";
    expect(parseBundle(emptyBundle.replace("config:", "config:" + b64(value))).config).toBe(value);
  });

  it("空输出失败", () => {
    expect(() => parseBundle("")).toThrow(/bundle/i);
  });
});
