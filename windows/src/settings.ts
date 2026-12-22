import { invoke } from "@tauri-apps/api/core";
import { check, settingsList } from "./settings-list.ts";
import { fail } from "./ui";

/** settings.json: the owner's own values by key, the same keys as the Mac app (docs/SETTINGS.md). */
let values: Record<string, unknown> = {};
let loaded = "";
const listeners: (() => void)[] = [];
const declared = new Map(settingsList.map((s) => [s.key, s]));

export async function loadSettings() {
  const next = await invoke<Record<string, unknown>>("settings");
  const text = JSON.stringify(next);
  if (text === loaded) return; // the window got the focus and nothing was edited by hand
  [values, loaded] = [next, text];
  for (const f of listeners) f();
}

/** What the file holds for a key, checked or not. */
export const stored = (key: string): unknown => values[key];

/** A setting's value, or `fallback`: its default. A value of the wrong kind, out of range or not an option is not used. */
export function setting<T>(key: string, fallback: T): T {
  const value = values[key], s = declared.get(key);
  const fits = value !== undefined && (s ? check(s, value) === null : typeof value === typeof fallback);
  return fits ? (value as T) : fallback;
}

/** Saves a setting; null, or its default, puts back the default. */
export async function setSetting(key: string, value: unknown) {
  if (JSON.stringify(value) === JSON.stringify(declared.get(key)?.fallback)) value = null;
  try {
    await invoke("set_setting", { key, value });
    await loadSettings();
  } catch (e) {
    await fail(e);
  }
}

/** Runs `f` after any setting changed. */
export const onSettings = (f: () => void) => void listeners.push(f);
