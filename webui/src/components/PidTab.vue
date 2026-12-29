<!-- SPDX-License-Identifier: GPL-3.0-only -->
<script setup lang="ts">
import { computed, onMounted, reactive, ref } from "vue";
import { getPidBundle, pgReload, pgSave } from "../api";
import { t } from "../i18n";
import { parseKV } from "../bridge";
import { normalizeCsv, pidConfBuild, validatePidComms, validatePidExcludes, validatePidUids } from "../ini";
import { mergeStatus, runSerial, setBanner, state, withBusy } from "../store";

const form = reactive({
  enabled: false,
  uids: "",
  comms: "",
  excludes: "",
  backendMode: "auto" as "auto" | "fp" | "kretprobe",
});
function parseBackendMode(v?: string): "auto" | "fp" | "kretprobe" {
  return v === "fp" || v === "kretprobe" ? v : "auto";
}
const ready = ref(false);
// 仅在用户主动切换为开启且目标为空时填入建议值，避免 bootstrap 加载时静默篡改表单
const PG_SUGGEST = { uids: "99000-99999", comms: "probe-*,canProbe*,ivecheck*", excludes: "nqiunativecheck" };
function onEnabledToggle(): void {
  if (!form.enabled) return;
  if (!form.uids.trim() && !form.comms.trim()) {
    form.uids = PG_SUGGEST.uids;
    form.comms = PG_SUGGEST.comms;
    if (!form.excludes.trim()) form.excludes = PG_SUGGEST.excludes;
  }
}

const st = computed(() => state.status);
const RESULT: Record<string, string> = {
  ok: "ok",
  unloaded: "unloaded",
  failed: "failed",
  unload_failed: "unload_failed",
  stale: "stale",
  no_ko: "no_ko",
  bad_conf: "bad_conf",
  paused: "paused",
  unsupported: "unsupported",
};

const err = ref("");

async function bootstrap(): Promise<void> {
  err.value = "";
  ready.value = false;
  try {
    await runSerial(async () => {
      // 一次命令取回配置 + 状态字段；不再为这一页跑完整 status
      const { conf, status } = await getPidBundle();
      const kv = parseKV(conf);
      form.enabled = (kv.enabled ?? "0") === "1";
      form.uids = kv.target_uids || "";
      form.comms = kv.target_comms || "";
      form.excludes = kv.exclude_comms || "";
      form.backendMode = parseBackendMode(kv.backend_mode);
      mergeStatus(status);
    });
  } catch (e) {
    err.value = (e as Error).message;
    setBanner("err", err.value);
  } finally {
    ready.value = true;
  }
}

onMounted(bootstrap);

async function doSave(): Promise<void> {
  await withBusy(async () => {
    let saved = false;
    let refreshed = false;
    let refreshAttempted = false;
    try {
      const uids = normalizeCsv(form.uids);
      const comms = normalizeCsv(form.comms);
      const excludes = normalizeCsv(form.excludes);
      if (form.enabled && !uids && !comms) {
        setBanner("err", t("pid.rules.need_target"));
        return;
      }
      const uv = validatePidUids(uids);
      if (!uv.ok) {
        setBanner("err", t("pid.rules.uids_invalid", { token: uv.token }));
        return;
      }
      const cv = validatePidComms(comms);
      if (!cv.ok) {
        const key = cv.code === "pos" ? "pid.rules.wildcard_pos" : cv.code === "broad" ? "pid.rules.wildcard_broad" : "pid.rules.comms_invalid";
        setBanner("err", t(key, { token: cv.token }));
        return;
      }
      const ev = validatePidExcludes(excludes);
      if (!ev.ok) {
        setBanner("err", t("pid.rules.excludes_invalid", { token: ev.token }));
        return;
      }
      form.uids = uids;
      form.comms = comms;
      form.excludes = excludes;
      const text = pidConfBuild({
        enabled: form.enabled ? 1 : 0,
        uids,
        comms,
        excludes,
        backend_mode: form.backendMode,
      });
      // 写入前由 pid_guard_ctl.sh 校验：非法值返回 rejected:，旧配置不会被覆盖
      const out = await pgSave(text);
      if (!/^saved$/m.test(out)) throw new Error(out.trim() || "save failed");
      saved = true;
      const result = await pgReload();
      if (result.code !== 0) {
        throw new Error(result.stderr.trim() || result.stdout.trim() || t("status.command_failed", { code: result.code }));
      }
      const outRes = (result.stdout.match(/^pid_guard_result=(.*)$/m)?.[1] || "").trim();
      refreshAttempted = true;
      try {
        const { status } = await getPidBundle();
        mergeStatus(status);
        refreshed = true;
      } catch {
        // post-reload status refresh is best-effort; do not mask a succeeded save+reload
      }
      const res = ((refreshed ? state.status.pid_guard_result : "") || outRes || "").trim();
      if (res && res !== "ok" && res !== "unloaded" && res !== "skipped") setBanner("info", res);
      else setBanner("ok", form.enabled ? t("msg.pg_on") : t("msg.pg_off"));
    } catch (e) {
      setBanner("err", t("msg.save_failed", { e: (e as Error).message }));
    } finally {
      if (saved && !refreshAttempted) {
        try {
          const { status } = await getPidBundle();
          mergeStatus(status);
        } catch {
          // status refresh best-effort
        }
      }
    }
  });
}

async function doRefresh(): Promise<void> {
  await withBusy(async () => {
    try {
      const { conf, status } = await getPidBundle();
      const kv = parseKV(conf);
      form.enabled = (kv.enabled ?? "0") === "1";
      form.uids = kv.target_uids || "";
      form.comms = kv.target_comms || "";
      form.excludes = kv.exclude_comms || "";
      form.backendMode = parseBackendMode(kv.backend_mode);
      mergeStatus(status);
    } catch (e) {
      setBanner("err", (e as Error).message);
    }
  });
}
</script>

<template>
  <div>
    <div class="grid-stats">
      <div class="stat">
      <b>{{ t("pid.matched") }}</b>
      <span>{{ st.pid_guard_matched === "" || st.pid_guard_matched === undefined ? "-" : st.pid_guard_matched }}</span>
    </div>
    <div class="stat" :class="{ ok: st.pid_guard_enabled === '1' }">
        <b>{{ t("pid.enabled") }}</b><span>{{ st.pid_guard_enabled === "1" ? t("common.yes") : t("common.no") }}</span>
      </div>
      <div class="stat" :class="{ ok: st.pid_guard_loaded === '1' }">
        <b>{{ t("pid.loaded") }}</b><span>{{ st.pid_guard_loaded === "1" ? t("common.yes") : t("common.no") }}</span>
      </div>
      <div class="stat" :class="{ bad: st.pid_guard_visible === '1' }">
        <b>{{ t("pid.visible") }}</b><span>{{ st.pid_guard_visible === "1" ? t("common.yes") : t("common.no") }}</span>
      </div>
      <div class="stat" :class="{ ok: st.pid_guard_hidden === '1' }">
        <b>{{ t("pid.hidden") }}</b><span>{{ st.pid_guard_hidden === "1" ? t("common.yes") : t("common.no") }}</span>
      </div>
      <div class="stat" :class="{ bad: st.pid_guard_result && st.pid_guard_result !== 'ok' && st.pid_guard_result !== 'unloaded' && st.pid_guard_result !== 'skipped' }">
        <b>{{ t("pid.result") }}</b><span>{{ RESULT[st.pid_guard_result] || st.pid_guard_result || "—" }}</span>
      </div>
      <div class="stat">
        <b>{{ t("pid.backend") }}</b><span class="mono">{{ st.pid_guard_backend || "—" }}</span>
      </div>
      <div class="stat span-all">
        <b>{{ t("pid.matches") }}</b><span class="mono">{{ st.pid_guard_comms || "—" }}</span>
      </div>
    </div>
    <p v-if="st.pid_guard_result === 'paused'" class="hint">
      {{ t("pid.paused.hint") }}
    </p>
    <p v-if="st.pid_guard_enabled === '1' && st.pid_guard_matched === '0'" class="hint">
      {{ t("pid.matched.zero") }}
    </p>

    <div class="card">
      <h2>{{ t("pid.rules") }} <span class="hint">Beta</span></h2>
      <div v-if="!ready" class="hint">{{ t("common.loading") }}</div>
      <div v-else-if="err" class="hint">
        {{ t("common.load_failed") }}：{{ err }}
        <div class="btn-row"><button class="btn ghost small" type="button" @click="bootstrap">{{ t("common.retry") }}</button></div>
      </div>
      <template v-else>
        <label class="row">
          <span>{{ t("pid.rules.enable") }}</span>
          <span class="switch"><input v-model="form.enabled" type="checkbox" @change="onEnabledToggle" /><i /></span>
        </label>
        <div class="field">
          <label>{{ t("pid.rules.uids") }}</label>
          <input v-model="form.uids" type="text" :placeholder="t('pid.rules.uids_ph')" />
        </div>
        <div class="field">
          <label>{{ t("pid.rules.comms") }}</label>
          <input v-model="form.comms" type="text" :placeholder="t('pid.rules.comms_ph')" />
        </div>
        <div class="field">
          <label>{{ t("pid.rules.excludes") }}</label>
          <input v-model="form.excludes" type="text" :placeholder="t('pid.rules.excludes_ph')" />
        </div>
        <div class="field">
          <label>{{ t("pid.rules.backend_mode") }}</label>
          <select v-model="form.backendMode">
            <option value="auto">{{ t("pid.rules.backend_auto") }}</option>
            <option value="fp">{{ t("pid.rules.backend_fp") }}</option>
            <option value="kretprobe">{{ t("pid.rules.backend_kretprobe") }}</option>
          </select>
        </div>
        <p class="hint">{{ t("pid.rules.hint") }}</p>
        <div class="btn-row">
          <button class="btn primary" type="button" :disabled="state.busy" @click="doSave">
            {{ state.busy ? t("common.busy") : t("common.save") }}
          </button>
          <button class="btn ghost" type="button" :disabled="state.busy" @click="doRefresh">
            {{ t("common.refresh") }}
          </button>
        </div>
      </template>
    </div>
  </div>
</template>
