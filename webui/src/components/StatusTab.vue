<!-- SPDX-License-Identifier: GPL-3.0-only -->
<script setup lang="ts">
import { computed, onMounted, ref } from "vue";
import Sheet from "./Sheet.vue";
import { applyRules, exportLog, getAnnouncement, loadAndApply, resumeAutoload, getDiagnostic, type DiagnosticCommand, type Announcement } from "../api";
import { t } from "../i18n";
import { refreshStatus, setBanner, state, withBusy } from "../store";

const s = computed(() => state.status);
const announce = ref<Announcement | null>(null);
const announceOpen = ref(false);
const resumeOpen = ref(false);
const diagnosticOpen = ref(false);
const diagnosticOutput = ref("");
const diagnosticName = ref<DiagnosticCommand>("loadstatus");
const diagnostics: DiagnosticCommand[] = ["loadstatus", "doctor", "compat"];
const diagnosticKeys = ["apply_result", "apply_fails", "fail_count", "crash_evidence", "boot_stage_completed", "backend_kind", "backend_interface_detected", "tool_query", "apatch_userland", "kernelpatch_kernel", "kernelpatch_version", "coexist_mode", "config_ksu", "config_ksu_susfs", "abi_match", "effect_verified", "sus_mount", "try_umount", "bootloader"];

function sourceText(value?: string, requested = false): string {
  const known = requested ? ["official", "fork"] : ["official", "fork", "builtin", "unknown", "none"];
  if (known.includes(value || "")) return t("status.source." + value);
  return value ? t("status.unknown_value", { value }) : t("status.unknown");
}
function requestedText(value?: string): string {
  return value === "1" ? t("common.on") : value === "0" ? t("common.off") : value ? t("status.unknown_value", { value }) : t("status.unknown");
}
function diagnosticText(key: string): string {
  const value = s.value[key];
  if (!value) return t("status.unknown");
  if (value.startsWith("stale:")) return t("status.stale", { value: value.slice(6) });
  if (value === "not_tested") return t("status.not_tested");
  if (value === "unknown") return t("status.unknown");
  return value;
}
const blRuntime = computed(() => s.value.kernel_bl_hide_status || t("status.unknown"));
// 属性层的内核节点只回一行 records=N；参数不存在就是这版 LKM 没带 spoof_prop。
const propRuntime = computed(() => s.value.prop_spoof_status || t("status.unknown"));
const abnormalities = computed(() => {
  const notes: string[] = [];
  const v = s.value;
  if (v.autoload === "paused") notes.push(t("status.paused"));
  if (v.lkm_source_requested === "fork" && v.lkm_source === "official") notes.push(t("status.source_mismatch"));
  if (v.kernel_bl_hide_requested === "1" && (v.kernel_bl_hide_status === "unsupported" || /(?:^|\s)(enabled=0|unsupported=\S+)/.test(v.kernel_bl_hide_status || ""))) notes.push(t("status.bl_inactive"));
  if (v.prop_spoof_requested === "1" && (!v.prop_spoof_status || v.prop_spoof_status === "unsupported")) notes.push(t("status.prop_inactive"));
  if (Number(v.apply_fails) > 0) notes.push(t("status.apply_failures", { count: v.apply_fails }));
  if (v.apply_result?.startsWith("stale:")) notes.push(t("status.stale", { value: v.apply_result.slice(6) }));
  else if (v.apply_result && !["success", "not_tested"].includes(v.apply_result)) notes.push(t("status.apply_result_value", { value: v.apply_result }));
  if (Number(v.fail_count) > 0) notes.push(t("status.load_failures", { count: v.fail_count }));
  if (v.crash_evidence && !["not_observed", "unavailable"].includes(v.crash_evidence)) notes.push(t("status.crash_value", { value: v.crash_evidence }));
  return notes;
});

async function doResume(): Promise<void> {
  await withBusy(async () => {
    try {
      const result = await resumeAutoload();
      if (result.code !== 0) throw new Error((result.stderr || result.stdout).trim() || t("status.command_failed", { code: result.code }));
      resumeOpen.value = false;
      await refreshStatus();
      setBanner("ok", t("status.resumed"));
    } catch (e) {
      setBanner("err", (e as Error).message);
    }
  });
}
async function doDiagnostic(command: DiagnosticCommand): Promise<void> {
  diagnosticName.value = command;
  diagnosticOpen.value = true;
  diagnosticOutput.value = "";
  await withBusy(async () => {
    try {
      const result = await getDiagnostic(command);
      diagnosticOutput.value = [result.stdout, result.stderr].filter(Boolean).join("\n").trim() || t("status.no_output");
      if (result.code !== 0) diagnosticOutput.value = t("status.command_failed", { code: result.code }) + "\n" + diagnosticOutput.value;
    } catch (e) {
      diagnosticOutput.value = (e as Error).message;
    }
  });
}

onMounted(async () => {
  announce.value = await getAnnouncement();
});

// 状态圆点：值命中 ok 列表为绿，命中 bad 列表为红，其余灰
function dotClass(v: string, okList: string[], badList: string[]): string {
  if (okList.includes(v)) return "dot ok";
  if (badList.includes(v)) return "dot bad";
  return "dot";
}

const backendText = computed(() => {
  const k = s.value.susfs_kernel || "";
  if (k === "builtin") return t("status.builtin");
  if (k === "lkm") return t("status.lkmkind");
  return t("common.none");
});

const lkmState = computed(() => {
  const v = s.value.lkm_present;
  if (v === "1") return t("status.loaded");
  if (v === "0") return t("status.not_loaded");
  return t("common.none");
});

async function doLoadApply(): Promise<void> {
  await withBusy(async () => {
    try {
      const r = await loadAndApply();
      if (r.code === 0) setBanner("ok", t("msg.applied"));
      else if (r.code === 5) setBanner("info", t("msg.partial"));
      else setBanner("err", (r.stderr || r.stdout || "").trim() || t("msg.apply_failed", { e: r.code }));
      await refreshStatus();
    } catch (e) {
      setBanner("err", t("msg.apply_failed", { e: (e as Error).message }));
    }
  });
}

async function doApplyOnly(): Promise<void> {
  await withBusy(async () => {
    try {
      const r = await applyRules();
      if (r.code === 0) setBanner("ok", t("msg.applied"));
      else if (r.code === 5) setBanner("info", t("msg.partial"));
      else setBanner("err", (r.stderr || r.stdout || "").trim() || t("msg.apply_failed", { e: r.code }));
      await refreshStatus();
    } catch (e) {
      setBanner("err", t("msg.apply_failed", { e: (e as Error).message }));
    }
  });
}

async function doRefresh(): Promise<void> {
  await withBusy(async () => {
    try {
      await refreshStatus();
    } catch (e) {
      setBanner("err", (e as Error).message);
    }
  });
}

async function doExport(): Promise<void> {
  await withBusy(async () => {
    try {
      const out = (await exportLog()).trim();
      const path = out.split(String.fromCharCode(10)).filter(Boolean).pop() || out;
      setBanner("ok", t("msg.exported", { p: path }), 8000);
    } catch (e) {
      setBanner("err", (e as Error).message);
    }
  });
}
</script>

<template>
  <div>
    <!-- hero：当前内核 + 两个 chip + 主动作 -->
    <div class="card hero">
      <p class="hero-label">{{ t("status.current_kernel") }}</p>
      <p class="hero-kernel mono">{{ s.kernel || "—" }}</p>
      <div class="chips">
        <span class="chip mono">{{ t("status.kmi") }} {{ s.kmi || "—" }}</span>
        <span class="chip mono lkm">LKM {{ s.lkm_version || "—" }}</span>
      </div>
      <div class="hero-actions">
        <button class="btn primary" type="button" :disabled="state.busy" @click="doLoadApply">
          {{ state.busy ? t("common.busy") : t("status.load_apply") }}
        </button>
        <button class="btn" type="button" :disabled="state.busy" @click="doApplyOnly">
          {{ t("status.apply_only") }}
        </button>
        <button class="btn" type="button" :disabled="state.busy" @click="doRefresh">
          {{ t("common.refresh") }}
        </button>
      </div>
    </div>

    <!-- 公告行：点击打开二级窗口（1.2.7 的 #announceModal） -->
    <div v-if="announce && announce.summary" class="card announce">
      <span class="badge-mini">{{ t("status.announce") }}</span>
      <span class="announce-text">{{ announce.summary }}</span>
      <button class="link-btn" type="button" @click="announceOpen = true">{{ t("status.detail") }}</button>
    </div>
    <Sheet v-if="announce" :open="announceOpen" :title="t('status.announce')" @close="announceOpen = false">
      <p class="announce-text">{{ announce.summary }}</p>
      <ul v-if="announce.items && announce.items.length" class="announce-list">
        <li v-for="(item, i) in announce.items" :key="i">{{ item }}</li>
      </ul>
      <p v-if="announce.updated" class="hint">{{ announce.updated }}</p>
      <template #actions>
        <a class="btn" href="https://susfs.stdawns.top/" target="_blank" rel="noopener">{{ t("status.release_page") }}</a>
        <button class="btn primary" type="button" @click="announceOpen = false">{{ t("common.close") }}</button>
      </template>
    </Sheet>

    <div v-if="abnormalities.length" class="card abnormal-card" role="status" data-testid="abnormal-summary">
      <h2>{{ t("status.attention") }}</h2>
      <ul><li v-for="note in abnormalities" :key="note">{{ note }}</li></ul>
    </div>
    <div class="card runtime-state">
      <h2>{{ t("status.requested_runtime") }}</h2>
      <div class="row"><span>{{ t("status.source_requested") }}</span><span data-testid="source-requested">{{ sourceText(s.lkm_source_requested, true) }}</span></div>
      <div class="row"><span>{{ t("status.source_actual") }}</span><span data-testid="source-actual">{{ sourceText(s.lkm_source) }}</span></div>
      <p class="hint">{{ t("config.fork.hint") }}</p>
      <div class="row"><span>{{ t("status.bl_requested") }}</span><span data-testid="bl-requested">{{ requestedText(s.kernel_bl_hide_requested) }}</span></div>
      <p>{{ t("status.bl_runtime") }}</p>
      <pre class="runtime-output" data-testid="bl-runtime">{{ blRuntime }}</pre>
      <p class="hint">{{ t("status.bl_runtime.hint") }}</p>
      <div class="row"><span>{{ t("status.prop_requested") }}</span><span data-testid="prop-requested">{{ requestedText(s.prop_spoof_requested) }}</span></div>
      <p>{{ t("status.prop_runtime") }}</p>
      <pre class="runtime-output" data-testid="prop-runtime">{{ propRuntime }}</pre>
      <p class="hint">{{ t("status.prop_runtime.hint") }}</p>
    </div>

    <!-- 指标：2 列，标签在上、值在下、带状态圆点 -->
    <div class="grid-stats">
      <div class="stat">
        <b>{{ t("status.lkm_state") }}</b>
        <span><i :class="dotClass(s.lkm_present || '', ['1'], ['0'])" />{{ lkmState }}</span>
      </div>
      <div class="stat">
        <b>{{ t("status.rules") }}</b>
        <span class="mono">{{ s.rules || "0" }}</span>
      </div>
      <div class="stat">
        <b>kernelsu {{ t("status.hidden") }}</b>
        <span><i :class="dotClass(s.hide_kernelsu || '', ['1'], ['0'])" />{{ s.hide_kernelsu === "1" ? t("status.hidden_yes") : t("status.hidden_no") }}</span>
      </div>
      <div class="stat">
        <b>{{ t("status.autoload") }}</b>
        <span data-testid="autoload-config">{{ requestedText(s.auto_load) }}</span>
        <small data-testid="autoload-runtime">{{ s.autoload === 'paused' ? t('status.paused') : s.autoload === 'ok' ? t('status.not_paused') : t('status.unknown') }}</small>
        <button v-if="s.autoload === 'paused'" class="btn ghost" type="button" :disabled="state.busy" data-testid="resume-open" @click="resumeOpen = true">{{ t("status.resume") }}</button>
      </div>
      <div class="stat">
        <b>ksu_susfs</b>
        <span><i :class="dotClass(s.ksu_bin || '', ['ok'], ['missing'])" />{{ s.ksu_bin || t("common.none") }}</span>
      </div>
      <div class="stat">
        <b>{{ t("status.selinux") }}</b>
        <span class="mono">{{ s.selinux || "—" }}</span>
      </div>
      <div class="stat">
        <b>{{ t("status.backend") }}</b>
        <span>{{ backendText }}</span>
      </div>
      <div class="stat" :class="{ bad: s.integrity && s.integrity !== 'ok' }">
        <b>{{ t("status.integrity") }}</b>
        <span><i :class="dotClass(s.integrity || '', ['ok'], ['modified', 'unknown'])" />{{ s.integrity || "—" }}</span>
      </div>
    </div>

    <Sheet :open="resumeOpen" :title="t('status.resume')" @close="resumeOpen = false">
      <p>{{ t("status.resume.confirm") }}</p>
      <template #actions>
        <button class="btn" type="button" :disabled="state.busy" @click="resumeOpen = false">{{ t("common.cancel") }}</button>
        <button class="btn primary" type="button" :disabled="state.busy" data-testid="resume-confirm" @click="doResume">{{ t("status.resume") }}</button>
      </template>
    </Sheet>
    <details class="card runtime-state">
      <summary>{{ t("status.diagnostics") }}</summary>
      <p class="hint">{{ t("status.diagnostics.hint") }}</p>
      <div v-for="key in diagnosticKeys" :key="key" class="row"><span>{{ t("diagnostic." + key) }}</span><span class="mono" :data-testid="'diag-' + key">{{ diagnosticText(key) }}</span></div>
      <div class="btn-row">
        <button v-for="command in diagnostics" :key="command" class="btn ghost" type="button" :disabled="state.busy" :data-testid="'diagnostic-' + command" @click="doDiagnostic(command)">{{ t("diagnostic.command." + command) }}</button>
      </div>
    </details>
    <Sheet :open="diagnosticOpen" :title="t('diagnostic.command.' + diagnosticName)" @close="diagnosticOpen = false">
      <pre class="runtime-output">{{ state.busy ? t("common.loading") : diagnosticOutput }}</pre>
      <template #actions><button class="btn" type="button" @click="diagnosticOpen = false">{{ t("common.close") }}</button></template>
    </Sheet>

    <!-- 运行环境 -->
    <p class="section-label">{{ t("status.env") }}</p>
    <div class="card">
      <div class="row"><span>{{ t("status.manager") }}</span><span>{{ s.root_manager || "—" }}</span></div>
      <div class="row"><span>{{ t("status.lkm_variant") }}</span><span class="mono">{{ s.lkm_variant || "—" }}</span></div>
      <div class="row"><span>ksu_susfs {{ t("status.path") }}</span><span class="mono">{{ s.ksu_bin_path || "—" }}</span></div>
      <div class="row"><span>WebUI {{ t("status.marker") }}</span><span>{{ s.marker === "1" ? t("common.yes") : t("status.not_created") }}</span></div>
      <div class="row"><span>{{ t("status.fail_count") }}</span><span class="mono">{{ s.fail_count || "0" }}</span></div>
      <div class="row"><span>{{ t("status.module_version") }}</span><span class="mono">{{ s.module_version || "—" }}</span></div>
      <p v-if="s.description" class="hint">{{ s.description }}</p>
      <div class="btn-row">
        <button class="btn ghost" type="button" :disabled="state.busy" @click="doExport">
          {{ t("status.export") }}
        </button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.runtime-output { white-space: pre-wrap; overflow-wrap: anywhere; max-height: 55vh; overflow: auto; font-size: 12px; }
.runtime-state .row { gap: 12px; align-items: flex-start; }
.runtime-state .row > span { min-width: 0; overflow-wrap: anywhere; }
.runtime-state .row > span:last-child { text-align: right; }
summary { cursor: pointer; }
</style>
