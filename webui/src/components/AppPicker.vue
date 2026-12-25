<!-- SPDX-License-Identifier: GPL-3.0-only -->
<script setup lang="ts">
import { computed, onBeforeUnmount, ref, watch } from "vue";
import { listInstalledApps, type AppEntry } from "../api";
import { t } from "../i18n";

const props = defineProps<{ open: boolean; title: string; hint?: string; selected: string[] }>();
const emit = defineEmits<{ (e: "close"): void; (e: "confirm", packages: string[]): void }>();

let cache: AppEntry[] | null = null;
const apps = ref<AppEntry[]>([]);
const loading = ref(false);
const error = ref("");
const query = ref("");
const chosen = ref<string[]>([]);
const showSystem = ref(false);
const visibleCount = ref(60);

const filtered = computed(() => {
  const q = query.value.trim().toLowerCase();
  const base = showSystem.value ? apps.value : apps.value.filter((a) => !a.system || chosen.value.includes(a.package));
  const list = q ? base.filter((a) => a.label.toLowerCase().includes(q) || a.package.toLowerCase().includes(q)) : base;
  const sel = new Set(chosen.value);
  return [...list].sort((a, b) => {
    const as = sel.has(a.package) ? 0 : 1;
    const bs = sel.has(b.package) ? 0 : 1;
    if (as !== bs) return as - bs;
    return a.label.localeCompare(b.label);
  });
});

const displayed = computed(() => filtered.value.slice(0, visibleCount.value));
const remaining = computed(() => Math.max(0, filtered.value.length - visibleCount.value));

function onListScroll(ev: Event): void {
  const el = ev.target as HTMLElement | null;
  if (!el || remaining.value <= 0) return;
  if (el.scrollTop + el.clientHeight >= el.scrollHeight - 240) {
    visibleCount.value += 60;
  }
}

function clearSelection(): void {
  chosen.value = [];
}

watch(query, () => {
  visibleCount.value = 60;
});

function toggle(pkg: string): void {
  const i = chosen.value.indexOf(pkg);
  if (i >= 0) chosen.value.splice(i, 1);
  else chosen.value.push(pkg);
}

function confirm(): void {
  emit("confirm", [...chosen.value]);
}

async function load(): Promise<void> {
  if (cache) {
    apps.value = cache;
    return;
  }
  if (loading.value) return;
  loading.value = true;
  error.value = "";
  try {
    cache = await listInstalledApps();
    apps.value = cache;
  } catch (e) {
    error.value = t("app_picker.load_failed") + ": " + (e as Error).message;
  } finally {
    loading.value = false;
  }
}

function onKey(ev: KeyboardEvent): void {
  if (ev.key === "Escape") emit("close");
}

watch(
  () => props.open,
  (open) => {
    if (open) {
      chosen.value = [...props.selected];
      query.value = "";
      showSystem.value = false;
      visibleCount.value = 60;
      error.value = "";
      document.addEventListener("keydown", onKey);
      document.body.classList.add("modal-open");
      void load();
    } else {
      document.removeEventListener("keydown", onKey);
      document.body.classList.remove("modal-open");
    }
  },
  { immediate: true },
);

onBeforeUnmount(() => {
  document.removeEventListener("keydown", onKey);
  document.body.classList.remove("modal-open");
});
</script>

<template>
  <div v-if="open" class="app-picker-screen" role="dialog" aria-modal="true">
    <div class="app-picker-head">
      <button class="btn ghost" type="button" @click="emit('close')">{{ t("app_picker.cancel") }}</button>
      <strong class="app-picker-title">{{ title }}</strong>
      <button class="btn primary" type="button" :disabled="loading" @click="confirm">{{ t("app_picker.confirm") }} ({{ chosen.length }})</button>
    </div>
    <div class="app-picker-search">
      <input v-model="query" type="search" :placeholder="t('app_picker.search')" :aria-label="t('app_picker.search')" />
      <button v-if="query" type="button" class="search-clear" aria-label="Clear" @click="query = ''">×</button>
    </div>
    <div class="app-picker-bar">
      <label class="app-picker-toggle">
        <span>{{ t("app_picker.show_system") }}</span>
        <span class="switch"><input type="checkbox" v-model="showSystem" @change="visibleCount = 60" /><i /></span>
      </label>
      <button v-if="chosen.length" type="button" class="link-btn" @click="clearSelection">
        {{ t("app_picker.clear_sel") }} ({{ chosen.length }})
      </button>
    </div>
    <p v-if="hint" class="hint app-picker-hint">{{ hint }}</p>
    <p v-if="loading" class="hint">{{ t("app_picker.loading") }}</p>
    <p v-else-if="error" class="hint app-picker-error">{{ error }}</p>
    <div v-else class="app-picker-list" @scroll.passive="onListScroll">
      <label v-for="a in displayed" :key="a.package" class="app-picker-row" :class="{ picked: chosen.includes(a.package) }">
        <input type="checkbox" :checked="chosen.includes(a.package)" @change="toggle(a.package)" />
        <img v-if="a.icon" :src="a.icon" class="app-icon" alt="" loading="lazy" />
        <span v-else class="app-icon app-icon-empty" aria-hidden="true">?</span>
        <span class="app-text">
          <span class="app-label">{{ a.label }}</span>
          <span class="app-pkg">{{ a.package }}</span>
        </span>
      </label>
      <button v-if="remaining > 0" type="button" class="btn ghost small app-picker-more" @click="visibleCount += 80">
        {{ t("app_picker.more", { n: remaining }) }}
      </button>
      <p v-if="!filtered.length" class="hint">{{ t("app_picker.empty") }}</p>
    </div>
  </div>
</template>

<style scoped>
.app-picker-screen {
  position: fixed;
  inset: 0;
  z-index: 120;
  display: flex;
  flex-direction: column;
  box-sizing: border-box;
  padding: calc(12px + env(safe-area-inset-top, 0px)) 14px calc(12px + env(safe-area-inset-bottom, 0px));
  background: var(--bg);
  color: var(--text);
}
.app-picker-head {
  display: flex;
  align-items: center;
  gap: 8px;
  justify-content: space-between;
}
.app-picker-title {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  text-align: center;
  font-size: 16px;
  font-weight: 700;
}
.app-picker-search {
  position: relative;
  margin-top: 10px;
}
.app-picker-search input {
  width: 100%;
  box-sizing: border-box;
  padding: 10px 34px 10px 12px;
  border-radius: var(--radius-sm);
  border: 1px solid var(--line);
  background: var(--card);
  color: var(--text);
  font: inherit;
}
.search-clear {
  position: absolute;
  right: 6px;
  top: 50%;
  transform: translateY(-50%);
  width: 24px;
  height: 24px;
  border: 0;
  border-radius: 50%;
  background: var(--card-2);
  color: var(--text-2);
  font-size: 16px;
  line-height: 1;
  cursor: pointer;
}
.app-picker-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  margin-top: 10px;
}
.app-picker-toggle {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 2px 2px;
  color: var(--text-2);
  font-size: 13px;
}
.app-picker-hint {
  margin-top: 8px;
}
.app-picker-error {
  color: var(--bad);
}
.app-picker-list {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  margin-top: 8px;
  padding: 0 12px;
  border: 1px solid var(--line);
  border-radius: var(--radius-sm);
  background: var(--card);
}
.app-picker-row {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 10px 2px;
  border-bottom: 1px solid var(--line);
  min-width: 0;
  content-visibility: auto;
  contain-intrinsic-size: 66px;
}
.app-picker-row.picked .app-label {
  color: var(--accent);
}
.app-picker-more {
  width: 100%;
  margin: 10px 0;
}
.app-picker-row:last-child {
  border-bottom: 0;
}
.app-picker-row input {
  width: 18px;
  height: 18px;
  flex: 0 0 auto;
}
.app-icon {
  width: 46px;
  height: 46px;
  flex: 0 0 auto;
  border-radius: 12px;
  object-fit: contain;
  background: var(--card-2);
}
.app-icon-empty {
  display: grid;
  place-items: center;
  color: var(--text-3);
  font-size: 18px;
}
.app-text {
  display: flex;
  flex-direction: column;
  gap: 3px;
  min-width: 0;
  flex: 1;
}
.app-label {
  color: var(--text);
  font-size: 15px;
  line-height: 1.25;
  overflow-wrap: anywhere;
}
.app-pkg {
  color: var(--text-3);
  font-family: var(--mono);
  font-size: 12px;
  line-height: 1.25;
  overflow-wrap: anywhere;
}
</style>
