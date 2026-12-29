<!-- SPDX-License-Identifier: GPL-3.0-only -->
<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from "vue";
import { clearLog, exportLog, getLogs } from "../api";
import { t } from "../i18n";
import { runSerial, setBanner, state, withBusy } from "../store";

type SectionId = "all" | "load" | "apply" | "crash" | "stats";
type LevelFilter = "all" | "issues";
type LineKind = "sec" | "err" | "ok" | "dim" | "plain";

interface LogEntry {
  text: string;
  section: Exclude<SectionId, "all">;
  kind: LineKind;
  isIssue: boolean;
}

const text = ref("");
const ready = ref(false);
const err = ref("");
const section = ref<SectionId>("all");
const level = ref<LevelFilter>("all");
const query = ref("");
const viewEl = ref<HTMLElement | null>(null);

const ISSUE_RE = /\[!\]|\bFAIL\b|\bfailed\b|\bOops\b|CFI failure|\bpanic\b|崩溃|错误|失败/i;
const OK_RE = /\[\+\]|=== apply ok|=== load ok/;
const DIM_RE = /^\[=\]|无命中跳过|无崩溃记录|无统计记录/;

function sectionFromHeader(name: string): Exclude<SectionId, "all"> {
  const n = name.trim().toLowerCase();
  if (n.startsWith("load")) return "load";
  if (n.startsWith("apply")) return "apply";
  if (n.startsWith("crash") || n.startsWith("pstore")) return "crash";
  if (n.startsWith("stats")) return "stats";
  return "apply";
}

function classifyLine(line: string): { kind: LineKind; isIssue: boolean } {
  const s = line.trim();
  if (/^={3,}/.test(s) && s.endsWith("===")) {
    if (s.includes("apply ok") || s.includes("load ok")) return { kind: "ok", isIssue: false };
    const isIssue = /\[!\]|done with warnings|跳过加载|跳过应用|暂停自动加载/.test(s);
    return { kind: "sec", isIssue };
  }
  const isInfoLine = /^(?:\[[^\]]+\]\s*)?\[i\]/.test(s);
  const isIndentedContinuation =
    /^ {2,}/.test(line) && !s.startsWith("[!]") && !/\b(Oops|CFI failure|Kernel panic|BUG:|Unable to handle)\b/i.test(s);
  if (isInfoLine || isIndentedContinuation) {
    if (/失败(?:=|\s+)[1-9]/.test(s)) return { kind: "err", isIssue: true };
    if (DIM_RE.test(s)) return { kind: "dim", isIssue: false };
    return { kind: "plain", isIssue: false };
  }
  if (ISSUE_RE.test(s)) return { kind: "err", isIssue: true };
  if (OK_RE.test(s)) return { kind: "ok", isIssue: false };
  if (DIM_RE.test(s)) return { kind: "dim", isIssue: false };
  return { kind: "plain", isIssue: false };
}

const parsed = computed(() => {
  const raw = text.value;
  if (!raw.trim()) return { hasSections: false, entries: [] as LogEntry[], present: new Set<Exclude<SectionId, "all">>() };
  const lines = raw.replace(/\r\n?/g, "\n").split("\n");
  while (lines.length && lines[lines.length - 1] === "") lines.pop();
  let cur: Exclude<SectionId, "all"> = "load";
  let hasSections = false;
  const present = new Set<Exclude<SectionId, "all">>();
  const entries: LogEntry[] = [];
  for (const line of lines) {
    const m = line.match(/^=====\s*(.+?)\s*=====$/);
    if (m) {
      hasSections = true;
      cur = sectionFromHeader(m[1] || "");
      present.add(cur);
      entries.push({ text: line, section: cur, kind: "sec", isIssue: false });
      continue;
    }
    const { kind, isIssue } = classifyLine(line);
    entries.push({ text: line, section: cur, kind, isIssue });
  }
  return { hasSections, entries, present };
});

const sectionTabs = computed<{ id: SectionId; label: string; issues: number }[]>(() => {
  if (!parsed.value.hasSections) return [];
  const counts: Record<Exclude<SectionId, "all">, number> = { load: 0, apply: 0, crash: 0, stats: 0 };
  for (const e of parsed.value.entries) {
    if (e.isIssue) counts[e.section]++;
  }
  const tabs: { id: SectionId; label: string; issues: number }[] = [
    { id: "all", label: t("log.tab.all"), issues: counts.load + counts.apply + counts.crash + counts.stats },
  ];
  for (const id of ["load", "apply", "crash", "stats"] as const) {
    if (parsed.value.present.has(id)) {
      tabs.push({ id, label: t(`log.tab.${id}`), issues: counts[id] });
    }
  }
  return tabs;
});

const sectionEntries = computed(() =>
  section.value === "all" || !parsed.value.hasSections
    ? parsed.value.entries
    : parsed.value.entries.filter((e) => e.section === section.value),
);

const issueCount = computed(() => sectionEntries.value.filter((e) => e.isIssue).length);

const filteredEntries = computed(() => {
  const q = query.value.trim().toLowerCase();
  return sectionEntries.value.filter((e) => {
    if (level.value === "issues" && !e.isIssue) return false;
    if (q && !e.text.toLowerCase().includes(q)) return false;
    return true;
  });
});

async function readLogs(): Promise<void> {
  err.value = "";
  try {
    text.value = await getLogs();
  } catch (e) {
    err.value = (e as Error).message;
    setBanner("err", err.value);
  } finally {
    ready.value = true;
  }
}

async function load(): Promise<void> {
  await runSerial(readLogs);
}

onMounted(load);

function scrollToBottom(): void {
  if (viewEl.value) viewEl.value.scrollTop = viewEl.value.scrollHeight;
}

async function doCopy(): Promise<void> {
  const payload = filteredEntries.value.map((e) => e.text).join("\n");
  if (!payload) return;
  try {
    if (navigator.clipboard && typeof navigator.clipboard.writeText === "function") {
      await navigator.clipboard.writeText(payload);
    } else {
      const ta = document.createElement("textarea");
      ta.value = payload;
      ta.setAttribute("readonly", "readonly");
      ta.style.position = "absolute";
      ta.style.left = "-9999px";
      document.body.appendChild(ta);
      ta.select();
      const ok = document.execCommand("copy");
      document.body.removeChild(ta);
      if (!ok) throw new Error("execCommand failed");
    }
    setBanner("ok", t("log.copy.done", { n: filteredEntries.value.length }), 3000);
  } catch {
    setBanner("err", t("log.copy.fail"), 4000);
  }
}

// 清理：两段式（第一次点击变成「确认清理」，3 秒内再点才执行），
// 避免误触把排查线索清掉；日志会轮转成 .1，不是直接删除。
const confirmClear = ref(false);
let confirmTimer: ReturnType<typeof setTimeout> | undefined;
onBeforeUnmount(() => {
  if (confirmTimer) clearTimeout(confirmTimer);
});

async function doClear(): Promise<void> {
  if (!confirmClear.value) {
    confirmClear.value = true;
    if (confirmTimer) clearTimeout(confirmTimer);
    confirmTimer = setTimeout(() => (confirmClear.value = false), 3000);
    return;
  }
  confirmClear.value = false;
  if (confirmTimer) clearTimeout(confirmTimer);
  await withBusy(async () => {
    try {
      const out = (await clearLog()).trim();
      if (!out.includes("cleared=")) throw new Error(out || "clear failed");
      setBanner("ok", t("log.clear.done"), 5000);
      await readLogs();
    } catch (e) {
      setBanner("err", (e as Error).message);
    }
  });
}

async function doExport(): Promise<void> {
  await withBusy(async () => {
    try {
      const out = (await exportLog()).trim();
      const path = out.split(/\r?\n/).filter(Boolean).pop() || out;
      setBanner("ok", t("msg.exported", { p: path }), 8000);
    } catch (e) {
      setBanner("err", (e as Error).message);
    }
  });
}
</script>

<template>
  <div class="card">
    <h2>{{ t("log.title") }}</h2>
    <div v-if="!ready" class="hint">{{ t("common.loading") }}</div>
    <template v-else-if="err">
      <div class="hint">{{ t("common.load_failed") }}：{{ err }}</div>
      <button class="btn ghost" type="button" :disabled="state.busy" @click="load">{{ t("common.refresh") }}</button>
    </template>
    <template v-else>
      <template v-if="text.trim()">
        <div v-if="sectionTabs.length" class="rule-tabs log-sections" role="tablist">
          <button
            v-for="tab in sectionTabs"
            :key="tab.id"
            type="button"
            :class="['rule-tab', { active: section === tab.id }]"
            :data-testid="`log-tab-${tab.id}`"
            @click="section = tab.id"
          >
            {{ tab.label }}<span v-if="tab.issues && tab.id !== 'all'" class="log-badge">{{ tab.issues }}</span>
          </button>
        </div>
        <div class="log-toolbar">
          <div class="log-filter-row">
            <button
              type="button"
              :class="['log-chip', { active: level === 'all' }]"
              data-testid="log-level-all"
              @click="level = 'all'"
            >
              {{ t("log.filter.all") }}
            </button>
            <button
              type="button"
              :class="['log-chip', 'issues', { active: level === 'issues' }]"
              data-testid="log-level-issues"
              @click="level = 'issues'"
            >
              {{ t("log.filter.issues", { n: issueCount }) }}
            </button>
            <span class="log-count">{{ t("log.count", { shown: filteredEntries.length, total: sectionEntries.length }) }}</span>
          </div>
          <div class="log-search-row">
            <input
              v-model="query"
              type="text"
              class="log-search"
              data-testid="log-search"
              :placeholder="t('log.search.ph')"
            />
            <button
              v-if="query"
              type="button"
              class="log-chip"
              data-testid="log-search-clear"
              @click="query = ''"
            >
              {{ t("log.search.clear") }}
            </button>
            <button type="button" class="log-chip" @click="scrollToBottom">{{ t("log.bottom") }}</button>
            <button
              type="button"
              class="log-chip"
              data-testid="log-copy"
              :disabled="!filteredEntries.length"
              @click="doCopy"
            >
              {{ t("log.copy") }}
            </button>
          </div>
        </div>
        <div v-if="filteredEntries.length" ref="viewEl" class="log-view mono" data-testid="log-view">
          <div
            v-for="(entry, idx) in filteredEntries"
            :key="idx"
            :class="['log-line', `log-${entry.kind}`]"
          >{{ entry.text || " " }}</div>
        </div>
        <p v-else class="hint">{{ t("log.no_match") }}</p>
      </template>
      <p v-else class="hint">{{ t("log.empty") }}</p>
      <div class="btn-row">
        <button class="btn ghost" type="button" :disabled="state.busy" @click="load">{{ t("common.refresh") }}</button>
        <button class="btn ghost" type="button" :disabled="state.busy" @click="doExport">{{ t("status.export") }}</button>
        <button
          :class="['btn', 'ghost', { danger: confirmClear }]"
          type="button"
          :disabled="state.busy"
          @click="doClear"
        >
          {{ confirmClear ? t("log.clear.confirm") : t("log.clear") }}
        </button>
      </div>
    </template>
  </div>
</template>
