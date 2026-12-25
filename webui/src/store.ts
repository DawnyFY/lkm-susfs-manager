import { reactive } from "vue";
import { getStatus } from "./api";

export type BannerKind = "" | "ok" | "err" | "info";

export interface AppState {
  status: Record<string, string>;
  wizard: { open: boolean; replay: boolean };
  busy: boolean;
  banner: { kind: BannerKind; text: string };
  loaded: boolean;
}

export const state = reactive<AppState>({
  status: {},
  wizard: { open: false, replay: false },
  busy: false,
  banner: { kind: "", text: "" },
  loaded: false,
});

let bannerTimer = 0;

/** 打开配置向导；replay=true 表示从关于页手动进来 */
export function openWizard(replay = true): void {
  state.wizard.replay = replay;
  state.wizard.open = true;
}

export function closeWizard(): void {
  state.wizard.open = false;
  state.wizard.replay = false;
}

export function setBanner(kind: BannerKind, text: string, ms = 4000): void {
  state.banner = { kind, text };
  if (bannerTimer) clearTimeout(bannerTimer);
  if (ms > 0) {
    bannerTimer = window.setTimeout(() => {
      state.banner = { kind: "", text: "" };
    }, ms);
  }
}

export function clearBanner(): void {
  state.banner = { kind: "", text: "" };
}

// 只更新部分字段（例如 PID 页只关心 pid_guard_*），避免为了一页跑完整 status
export function mergeStatus(patch: Record<string, string>): void {
  state.status = { ...state.status, ...patch };
  state.loaded = true;
}

// 顶部徽章的语义判定（唯一实现）：App.vue 只负责把 kind 映射成文案与颜色，
// 这样「红点却说运行中」这类不一致可以在单元测试里直接锁住。
//   detecting     还没读到状态
//   off           SUSFS 没就绪 / LKM 没加载
//   integrity_bad 完整性自检失败
//   apply_failed  规则应用失败
//   paused        开机守卫暂停了自动加载（再失败两次就会自禁用，必须显式暴露）
//   running       正常
export type PillKind =
  | "detecting"
  | "off"
  | "integrity_bad"
  | "apply_failed"
  | "paused"
  | "running";

export function pillKind(): PillKind {
  if (!state.loaded) return "detecting";
  const s = state.status;
  if (s.susfs_kernel === "none" || (s.susfs_kernel !== "builtin" && s.lkm_present === "0")) return "off";
  if (s.integrity && s.integrity !== "ok") return "integrity_bad";
  if (s.apply_result === "failed") return "apply_failed";
  if (s.autoload === "paused") return "paused";
  return "running";
}

export async function refreshStatus(): Promise<void> {
  const s = await getStatus();
  state.status = s;
  state.loaded = true;
}

// 串行队列：并发调用排队执行，绝不丢弃。
// 之前这里是「busy 时直接 return」，导致切页签时 onMounted 的加载被悄悄丢掉，
// 组件永远停在「读取中…」。
let queue: Promise<unknown> = Promise.resolve();

export function runSerial<T>(fn: () => Promise<T>): Promise<T> {
  const next = queue.then(fn, fn);
  queue = next.then(
    () => undefined,
    () => undefined
  );
  return next;
}

// 排队中或执行中的任务数：>0 表示界面应当禁用交互按钮。
// 用计数而不是布尔（audit M5）：布尔在「两个并发任务」时，第一个结束时就把 busy 清掉，
// 界面会把按钮重新启用，而此时第二个任务还在跑。
let liveTasks = 0;

// 用户主动操作（按钮）：一律进串行队列，busy 覆盖「排队中 + 执行中」。
//
// 契约（frontend-audit 2026-12 复核）：任务体内部**不要**再调用 withBusy。
// runSerial 是串行队列，内层会等外层结束 → 自己等自己 → busy 永远为 true（卡在"处理中"）。
// 需要复用的内部动作写成非排队函数，例如 LogTab 的 readLogs()、ConfigTab 的 loadAll()，
// 由事件入口负责排队。
//
// 旧实现用 taskDepth>0 判断「是否嵌套」，把**独立的**并发调用也当成嵌套直接执行，
// 于是两个任务的执行区间可以重叠（实测 events=[A-start, B-start]），串行队列形同虚设。
// 那个捷径已删：只有真正在排队才算串行，嵌套由上面的契约禁止。
export async function withBusy<T>(fn: () => Promise<T>): Promise<T> {
  liveTasks += 1;
  state.busy = true;
  try {
    return await runSerial(fn);
  } finally {
    liveTasks -= 1;
    if (liveTasks < 0) liveTasks = 0;
    state.busy = liveTasks > 0;
  }
}
