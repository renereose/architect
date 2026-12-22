import { invoke } from "@tauri-apps/api/core";
import { type Setting, check, settingsList } from "./settings-list.ts";
import { fail } from "./ui";

/** settings.json: the owner's own values by key, the same keys as the Mac app (docs/SETTINGS.md). */
let values: Record<string, unknown> = {};
let loaded = "";
const listeners: (() => void)[] = [];
let declared = new Map(settingsList.map((s) => [s.key, s]));
/** What the plugins that are on add: values under the owner's, settings of their own, and shortcuts. */
let plugged = { defaults: {} as Record<string, unknown>, declared: [] as Setting[], keys: {} as Record<string, string> };

export function plugSettings(next: typeof plugged) {
  if (JSON.stringify(next) === JSON.stringify(plugged)) return;
  plugged = next;
  declared = new Map([...settingsList, ...next.declared].map((s) => [s.key, s]));
  for (const f of listeners) f();
}
export const pluginSettings = () => plugged.declared;

export async function loadSettings() {
  const next = await invoke<Record<string, unknown>>("settings");
  const text = JSON.stringify(next);
  if (text === loaded) return; // the window got the focus and nothing was edited by hand
  [values, loaded] = [next, text];
  for (const f of listeners) f();
}

/** What the file holds for a key, checked or not. */
export const stored = (key: string): unknown => values[key];

/** A setting's value, or a plugin's for it, or `fallback`: its default. A value of the wrong kind, out of range or not an option is not used. */
export function setting<T>(key: string, fallback: T): T {
  const value = values[key], s = declared.get(key);
  const fits = value !== undefined && (s ? check(s, value) === null : typeof value === typeof fallback);
  // Shortcuts are merged: the owner's win one by one.
  if (key === "keys") return { ...plugged.keys, ...(fits ? (value as object) : {}) } as T;
  return fits ? (value as T) : Object.hasOwn(plugged.defaults, key) ? (plugged.defaults[key] as T) : fallback;
}

/** Saves a setting; null, or its default, puts back the default. */
export async function setSetting(key: string, value: unknown) {
  // The built-in default is kept when a plugin has another one: then it is a choice.
  if (!Object.hasOwn(plugged.defaults, key) && JSON.stringify(value) === JSON.stringify(declared.get(key)?.fallback)) value = null;
  try {
    await invoke("set_setting", { key, value });
    await loadSettings();
  } catch (e) {
    await fail(e);
  }
}

/** Runs `f` after any setting changed. */
export const onSettings = (f: () => void) => void listeners.push(f);
