/** What the command palette lists and the shortcuts run. No DOM in here: scripts/test.mjs runs it in Node. */
import { remote } from "./remote.ts";

export interface Command {
  /** As in the Mac app's Commands.swift, such as "code.quickOpen". */
  id: string;
  title: string;
  /** Such as "ctrl+shift+f". */
  keys?: string;
  /** Whether it can run now. */
  when?(): boolean;
  run(): unknown;
}
export const commands: Command[] = [];
/** Adds commands; one with a known id replaces that one. */
export function addCommands(...more: Command[]) {
  for (const c of more) {
    const i = commands.findIndex((x) => x.id === c.id);
    if (i < 0) commands.push(c);
    else commands[i] = c;
  }
}

// MARK: shortcuts

const named = ["return", "escape", "space", "tab", "delete", "up", "down", "left", "right", "pageup", "pagedown", "home", "end",
  ...Array.from({ length: 12 }, (_, i) => `f${i + 1}`)];
const modifiers: Record<string, string> = { ctrl: "ctrl", control: "ctrl", cmd: "ctrl", command: "ctrl", alt: "alt", opt: "alt", option: "alt", shift: "shift" };
const canonical = (mods: Set<string>, key: string) => [...["ctrl", "alt", "shift"].filter((m) => mods.has(m)), key].join("+");

/** The canonical text of a shortcut ("cmd" reads as Ctrl), or null. Without `bare` it needs Ctrl or Alt or be a function key, so it never takes plain typing. */
export function parseShortcut(text: string, bare = false): string | null {
  const parts = text.toLowerCase().split("+");
  const key = parts.pop()!;
  if (!named.includes(key) && [...key].length !== 1) return null;
  const mods = new Set<string>();
  for (const word of parts) {
    const m = modifiers[word];
    if (!m || mods.has(m)) return null;
    mods.add(m);
  }
  if (!bare && !mods.has("ctrl") && !mods.has("alt") && !/^f\d+$/.test(key)) return null;
  return canonical(mods, key);
}

export interface Press {
  key: string;
  code: string;
  ctrlKey: boolean;
  shiftKey: boolean;
  altKey: boolean;
  metaKey: boolean;
  getModifierState?(key: string): boolean;
}

const keyNames: Record<string, string> = {
  Enter: "return", Escape: "escape", " ": "space", Tab: "tab", Backspace: "delete", Delete: "delete",
  ArrowUp: "up", ArrowDown: "down", ArrowLeft: "left", ArrowRight: "right", PageUp: "pageup", PageDown: "pagedown", Home: "home", End: "end",
};

/** A key press as a shortcut's text; null for a modifier alone and for what AltGr types. */
export function pressed(e: Press, mac = remote): string | null {
  // On a Mac, Cmd is what Ctrl is here, and Ctrl belongs to the programs in a terminal.
  if (mac) e = { key: e.key, code: e.code, shiftKey: e.shiftKey, altKey: e.altKey, ctrlKey: e.metaKey, metaKey: e.ctrlKey };
  if (e.metaKey || e.getModifierState?.("AltGraph")) return null;
  let key = keyNames[e.key] ?? (/^F\d+$/.test(e.key) ? e.key.toLowerCase() : "");
  // Digits by their place: with Shift, or on a French keyboard, the key types another sign. Letters of other alphabets too.
  if (!key) key = /^Digit\d$/.test(e.code) ? e.code.slice(5) : /^[\x21-\x7e]$/.test(e.key) ? e.key.toLowerCase() : /^Key[A-Z]$/.test(e.code) ? e.code.slice(3).toLowerCase() : "";
  if (!key) return null;
  return canonical(new Set([e.ctrlKey && "ctrl", e.altKey && "alt", e.shiftKey && "shift"].filter(Boolean) as string[]), key);
}

/** Where the keyboard is. */
export type Place = "other" | "button" | "input" | "editor" | "terminal";

/**
 * Whether a shortcut may run a command from where the keyboard is.
 * Plain typing (no Ctrl or Alt, not a function key) stays with inputs, the editor and the terminal; Space and Return stay
 * with a focused button. Text fields keep Ctrl+A, C, V, X, Z, Y and Ctrl with arrows or Backspace.
 * The terminal keeps everything a shell or a program in it may want: plain Ctrl+letter, Alt and function keys. Only
 * Ctrl+Shift+anything, Ctrl+1…9, Ctrl+, and Ctrl+Tab work there. On a Mac the shortcut key is Cmd, which no shell wants.
 */
export function allowed(shortcut: string, place: Place, mac = remote): boolean {
  const parts = shortcut.split("+");
  const key = parts.pop()!;
  const ctrl = parts.includes("ctrl"), alt = parts.includes("alt"), shift = parts.includes("shift");
  const plain = !ctrl && !alt && !/^f\d+$/.test(key);
  if (place === "other") return true;
  if (place === "button") return !(plain && (key === "space" || key === "return"));
  if (place === "terminal") return ctrl && (mac || (!alt && (shift || /^([1-9]|,|tab)$/.test(key))));
  if (plain) return false;
  return !(ctrl && !alt && /^([acvxzy]|up|down|left|right|delete|home|end)$/.test(key));
}

/** A command's shortcut with the owner's `keys` over it: "" or bad text is none. Only task commands may have a bare key. */
export function keysOf(c: Command, own: Record<string, string>): string | null {
  const text = own[c.id];
  if (text === undefined) return c.keys ? parseShortcut(c.keys, true) : null;
  return parseShortcut(text, c.id.startsWith("tasks."));
}

/** The first command with this shortcut that can run now. */
export const commandFor = (shortcut: string, own: Record<string, string>, list: Command[] = commands) =>
  list.find((c) => keysOf(c, own) === shortcut && (c.when?.() ?? true));

const words: Record<string, string> = { ctrl: remote ? "Cmd" : "Ctrl", alt: "Alt", shift: "Shift", return: "Enter", escape: "Esc", space: "Space", tab: "Tab", delete: "Delete",
  up: "↑", down: "↓", left: "←", right: "→", pageup: "Page Up", pagedown: "Page Down", home: "Home", end: "End" };
/** For showing: "Ctrl+Shift+P". */
export const shown = (shortcut: string) => shortcut.split("+").map((p) => words[p] ?? p.toUpperCase()).join("+");
