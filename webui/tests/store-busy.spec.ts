// SPDX-License-Identifier: GPL-3.0-only
// withBusy / runSerial 的串行契约回归。
//
// 两代历史 bug：
//   1) busy 时直接 return → 切页签的加载被悄悄丢掉，组件停在「读取中…」。
//   2) 用 taskDepth>0 判断嵌套 → 独立的并发任务被当成嵌套**直接执行**，
//      两个任务的执行区间重叠（实测 events=[A-start, B-start]），串行队列失效。
// 现契约：事件入口一律进串行队列；任务体内部不得再调 withBusy（需要复用就写非排队函数）。
import { describe, expect, it } from "vitest";
import { runSerial, state, withBusy } from "../src/store";

// 只让微任务跑完，不用 sleep 做时序证明
async function flush(): Promise<void> {
  for (let i = 0; i < 8; i++) await Promise.resolve();
}

describe("withBusy 串行契约", () => {
  it("并发调用严格串行，执行区间不重叠", async () => {
    const calls: string[] = [];
    let releaseA: () => void = () => {};
    const gateA = new Promise<void>((r) => (releaseA = r));

    const p1 = withBusy(async () => {
      calls.push("A-start");
      await gateA;
      calls.push("A-end");
    });
    const p2 = withBusy(async () => {
      calls.push("B-start");
      calls.push("B-end");
    });

    await flush();
    // 旧实现这里 B-start 已经和 A 并发了
    expect(calls).toEqual(["A-start"]);
    expect(state.busy).toBe(true);

    releaseA();
    await Promise.all([p1, p2]);

    expect(calls).toEqual(["A-start", "A-end", "B-start", "B-end"]);
    expect(state.busy).toBe(false);
  });

  it("排队中 busy 保持 true，不会在第一个任务结束时提前复位（audit M5）", async () => {
    let releaseFirst: () => void = () => {};
    const gate = new Promise<void>((r) => (releaseFirst = r));

    const p1 = withBusy(async () => {
      await gate;
    });
    const p2 = withBusy(async () => {
      expect(state.busy).toBe(true);
    });

    await flush();
    expect(state.busy).toBe(true);

    releaseFirst();
    await p1;
    // p1 已结束，p2 还在排队/执行
    expect(state.busy).toBe(true);

    await p2;
    expect(state.busy).toBe(false);
  });

  it("任务内部能读到 busy=true", async () => {
    let seen = false;
    await withBusy(async () => {
      seen = state.busy;
    });
    expect(seen).toBe(true);
    expect(state.busy).toBe(false);
  });

  it("任务抛错不阻塞后续任务，busy 复位", async () => {
    const calls: string[] = [];
    const bad = withBusy(async () => {
      calls.push("bad");
      throw new Error("boom");
    });
    const good = withBusy(async () => {
      calls.push("good");
    });

    await expect(bad).rejects.toThrow("boom");
    await good;

    expect(calls).toEqual(["bad", "good"]);
    expect(state.busy).toBe(false);
  });

  it("runSerial 与 withBusy 共用一条队列，保持提交顺序", async () => {
    const calls: string[] = [];
    let release: () => void = () => {};
    const gate = new Promise<void>((r) => (release = r));

    const a = runSerial(async () => {
      calls.push("serial-start");
      await gate;
      calls.push("serial-end");
    });
    const b = withBusy(async () => {
      calls.push("busy");
    });

    await flush();
    expect(calls).toEqual(["serial-start"]);

    release();
    await Promise.all([a, b]);
    expect(calls).toEqual(["serial-start", "serial-end", "busy"]);
    expect(state.busy).toBe(false);
  });
});
