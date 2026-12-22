import { invoke } from "@tauri-apps/api/core";
import { fail } from "./ui";

/** settings.json: the owner's own values by key, the same keys as the Mac app (docs/SETTINGS.md). */
let values: Record<string, unknown> = {};
const listeners: (() => void)[] = [];

export async function loadSettings() {
  values = await invoke<Record<string, unknown>>("settings");
  for (const f of listeners) f();
}

/** A setting's value, or `fallback`: its default, as in the Mac app's Settings.swift. */
export const setting = <T>(key: string, fallback: T): T => (typeof values[key] === typeof fallback ? (values[key] as T) : fallback);

/** Saves a setting; null puts back its default. */
export async function setSetting(key: string, value: unknown) {
  try {
    await invoke("set_setting", { key, value });
    await loadSettings();
  } catch (e) {
    await fail(e);
  }
}

/** Runs `f` after any setting changed. */
export const onSettings = (f: () => void) => void listeners.push(f);
