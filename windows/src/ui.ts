import { invoke } from "@tauri-apps/api/core";
import { ask, message } from "@tauri-apps/plugin-dialog";

export function element<K extends keyof HTMLElementTagNameMap>(tag: K, text = "", className = ""): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag);
  e.textContent = text;
  e.className = className;
  return e;
}

export function button(label: string, action: () => unknown, className = "") {
  const b = element("button", label, className);
  b.type = "button";
  b.onclick = action;
  return b;
}

export const find = <T extends HTMLElement>(selector: string) => document.querySelector<T>(selector)!;
export const count = (n: number, word: string) => `${n} ${word}${n === 1 ? "" : "s"}`;
export const fail = (error: unknown) => message(String(error), { title: "Architect", kind: "error" });

export const confirm = (title: string, text: string, okLabel: string) =>
  ask(text, { title, kind: "warning", okLabel, cancelLabel: "Cancel" });

/** Runs a command; tells the owner and gives undefined when it fails, else null or what it returns. */
export async function run<T>(command: string, args: Record<string, unknown> = {}): Promise<T | undefined> {
  try {
    return await invoke<T>(command, args);
  } catch (error) {
    await fail(error);
  }
}
