/**
 * This interface inside Architect on a Mac, which works on this PC through src-tauri/src/remote.rs. It is loaded before
 * all others and gives @tauri-apps/api what Tauri's own window does: calls go out through the Mac app, and their
 * answers, events and terminal output come back as frames. What would open on the PC's screen is asked here instead.
 *
 * The Mac app's side of it is Sources/Architect/Remote/RemotePage.swift. It gives the page two message handlers, `call`
 * (a call as JSON) and `architect` (see `tell`), and the address /frames, and calls `window.architect`.
 */
import { app } from "./app.ts";

type Handler = { postMessage(message: unknown): unknown };
type Json = Record<string, unknown>;
declare global {
  interface Window {
    webkit?: { messageHandlers?: { call?: Handler; architect?: Handler } };
    /** What the Mac app calls. main.ts fills it in. */
    architect?: {
      select(project: string, tab?: string): void;
      hide(): void;
      addProject(): void;
      unsaved(): string[];
      /** Runs a command of the page by its id, such as "terminal.new". */
      run(command: string): void;
      /** Something the Mac's browser logged becomes a task. */
      addTask(project: string, title: string, detail: string): void;
      /** A project of the Mac goes on here. */
      continueHere(project: Moving): void;
      /** The connection was lost and is there again; `here`: the owner is at the Mac, so a project may show. */
      again(here: boolean): void;
    };
  }
}

export interface Moving {
  /** The Mac's id for it, which `continued` tells back once it is here. */
  id: string;
  name: string;
  remote: string;
  branch: string;
  board: Record<string, unknown> & { tasks: unknown[] };
}

const mac = typeof window === "undefined" ? undefined : window.webkit?.messageHandlers;
/** Whether this page runs in Architect on a Mac. */
export const remote = !!mac?.architect && !!mac.call;

/**
 * Tells the Mac app something, one key each: `projects` for its sidebar, `selected` (the page went to another project by
 * itself), `browser` (where its own browser goes over this page, or null), `go` (a page of this PC to show in it), `open`
 * (a web address), `copy` (a text), `notify`, `continued` (a project of the Mac is here now), `reload` (load this page
 * anew).
 */
export function tell(message: Json) {
  if (remote) mac!.architect!.postMessage(message);
}

// MARK: frames

/** Splits what comes in into frames: a kind (1 byte), a length (4 bytes), and that much. */
export function frames(take: (kind: number, data: Uint8Array<ArrayBuffer>) => void) {
  let waiting: Uint8Array[] = [];
  let size = 0;
  return (chunk: Uint8Array) => {
    waiting.push(chunk);
    size += chunk.length;
    while (size >= 5) {
      if (waiting[0].length < 5) waiting = [join(waiting, size)];
      const length = new DataView(waiting[0].buffer, waiting[0].byteOffset).getUint32(1);
      if (size < 5 + length) return;
      const all = join(waiting, size);
      take(all[0], all.slice(5, 5 + length));
      waiting = [all.subarray(5 + length)];
      size -= 5 + length;
    }
  };
}

function join(parts: Uint8Array[], size: number) {
  if (parts.length === 1) return parts[0];
  const all = new Uint8Array(size);
  let at = 0;
  for (const p of parts) (all.set(p, at), (at += p.length));
  return all;
}

// MARK: what Tauri's window has

const callbacks = new Map<number, (data: unknown) => void>();
const calls = new Map<number, { resolve(value: unknown): void; reject(why: unknown): void }>();
const listeners = new Map<string, Set<number>>();
let last = 0;

function transformCallback(f?: (data: unknown) => void, once = false) {
  const id = crypto.getRandomValues(new Uint32Array(1))[0]; // also a channel's id, which has to be the only one on the PC
  callbacks.set(id, (data) => {
    if (once) callbacks.delete(id);
    f?.(data);
  });
  return id;
}

const nothing = ["plugin_theme", "browser_do", "browser_close", "browser_url"];

async function invoke(cmd: string, args: Json = {}): Promise<unknown> {
  const local = here[cmd];
  if (local) return local(args);
  if (nothing.includes(cmd) || cmd.startsWith("plugin:window|") || cmd.startsWith("plugin:event|")) return null;
  const id = ++last;
  return new Promise((resolve, reject) => {
    calls.set(id, { resolve, reject });
    mac!.call!.postMessage(JSON.stringify({ id, cmd, args }));
  });
}

function hear(kind: number, data: Uint8Array<ArrayBuffer>) {
  if (kind === 1) {
    const head = new DataView(data.buffer, data.byteOffset);
    return callbacks.get(head.getUint32(0))?.({ index: head.getUint32(4), message: data.slice(8).buffer });
  }
  const m = JSON.parse(new TextDecoder().decode(data));
  if (m.event) for (const id of listeners.get(m.event) ?? []) callbacks.get(id)?.({ event: m.event, id, payload: m.payload });
  else if (m.channel !== undefined) callbacks.get(m.channel)?.({ index: m.index, message: m.message });
  else {
    const call = calls.get(m.id);
    calls.delete(m.id);
    if ("error" in m) call?.reject(m.error);
    else call?.resolve(m.ok);
  }
}

const local = /^http:\/\/(localhost|127\.\d+\.\d+\.\d+|0\.0\.0\.0|\[::1?\])(:\d+)?(\/|$)/i;

/** A page of this PC shows in the Mac app's own browser, through the connection; any other in the Mac's. */
function openPage(url: string) {
  const p = app.current();
  if (!local.test(url)) return tell({ open: url });
  if (!p) return;
  app.select(p.id, "Browser");
  tell({ go: url });
}

/** What is done here instead of on the PC. */
const here: Record<string, (args: any) => unknown> = {
  "plugin:event|listen": ({ event, handler }: { event: string; handler: number }) => {
    listeners.set(event, (listeners.get(event) ?? new Set()).add(handler));
    return handler;
  },
  "plugin:dialog|message": ({ message, title, buttons }) => question(title ?? "Architect", message, labels(buttons)),
  "plugin:dialog|open": async ({ options }) => {
    const path = await choose(options.title ?? "Choose a folder");
    return path && options.multiple ? [path] : path;
  },
  "plugin:dialog|save": ({ options }) => choose(options.title ?? "Save on the PC", String(options.defaultPath ?? "").split(/[\\/]/).pop()),
  browser_go: ({ url }) => openPage(url),
  open_url: ({ url }) => openPage(url),
  notify: (notice) => tell({ notify: notice }),
  reveal: async ({ path }) => {
    if ((await question("It is on the PC", path, ["Close", "Copy path"])) === "Copy path") tell({ copy: path });
  },
};

/** The labels a dialog's buttons are asked with, the one that closes it first. The answer is a label. */
function labels(buttons: unknown): string[] {
  if (buttons === "YesNo") return ["No", "Yes"];
  if (buttons === "OkCancel") return ["Cancel", "Ok"];
  const b = buttons as { OkCancelCustom?: [string, string]; OkCustom?: string } | undefined;
  if (b?.OkCancelCustom) return [b.OkCancelCustom[1], b.OkCancelCustom[0]];
  return [b?.OkCustom ?? "Ok"];
}

// MARK: dialogs in the page

function box(title: string) {
  const d = document.createElement("dialog"), h = document.createElement("h2"), foot = document.createElement("menu");
  d.className = "remote-dialog";
  h.textContent = title;
  d.setAttribute("aria-label", title);
  d.append(h);
  d.addEventListener("close", () => d.remove());
  document.body.append(d);
  return { d, foot };
}

function push(foot: HTMLElement, label: string, action: () => unknown, main = false) {
  const b = document.createElement("button");
  b.type = "button";
  b.textContent = label;
  if (main) b.className = "primary";
  b.onclick = action;
  foot.append(b);
  return b;
}

function question(title: string, text: string, answers: string[]): Promise<string> {
  const { d, foot } = box(title);
  const p = document.createElement("p");
  p.textContent = text;
  d.append(p, foot);
  return new Promise((done) => {
    let answer = answers[0];
    answers.forEach((label, i) => push(foot, label, () => ((answer = label), d.close()), i === answers.length - 1).toggleAttribute("autofocus", i === answers.length - 1));
    d.addEventListener("close", () => done(answer));
    d.showModal();
  });
}

/** Says what goes on until the returned function is called. */
export function busy(title: string, text: string) {
  const { d } = box(title), p = document.createElement("p");
  p.textContent = text;
  d.append(p);
  d.oncancel = (e) => e.preventDefault();
  d.showModal();
  return () => d.close();
}

/** A folder of the PC, or with `name` a new file in one; null when cancelled. */
function choose(title: string, name?: string): Promise<string | null> {
  const { d, foot } = box(title);
  const at = document.createElement("input"), list = document.createElement("div"), problem = document.createElement("small");
  const file = document.createElement("input");
  at.setAttribute("aria-label", "Folder on the PC");
  at.spellcheck = file.spellcheck = false;
  list.className = "remote-folders";
  problem.setAttribute("role", "status");
  const inside = (folder: string, child: string) => (/[\\/]$/.test(folder) || !folder ? folder + child : folder + (folder.includes("\\") || /^[A-Z]:/i.test(folder) ? "\\" : "/") + child);
  const go = async (path: string | null) => {
    try {
      const found = (await invoke("folders", { path })) as { path: string; parent: string | null; folders: string[] };
      at.value = found.path;
      problem.textContent = "";
      const rows = found.folders.map((f) => [f, inside(found.path, f)]);
      if (found.parent !== null) rows.unshift(["↑ Up", found.parent]);
      list.replaceChildren();
      for (const [label, to] of rows) push(list, label, () => go(to));
      list.scrollTop = 0;
      ok.disabled = !found.path;
    } catch (e) {
      problem.textContent = String(e);
      ok.disabled = true;
    }
  };
  at.onchange = () => go(at.value.trim());
  d.append(at, list);
  if (name !== undefined) {
    file.value = name;
    file.setAttribute("aria-label", "Name");
    d.append(file);
  }
  d.append(problem, foot);
  let answer: string | null = null;
  push(foot, "Cancel", () => d.close());
  const ok = push(foot, name === undefined ? "Choose this folder" : "Save here", () => {
    answer = name === undefined ? at.value : file.value.trim() ? inside(at.value, file.value.trim()) : null;
    d.close();
  }, true);
  void go(null);
  return new Promise((done) => {
    d.addEventListener("close", () => done(answer));
    d.showModal();
  });
}

// MARK: start

/** Hears what comes from the PC until the connection ends. The Mac app connects again by itself, and then says so. */
async function listen() {
  const take = frames(hear);
  try {
    const reader = (await fetch("/frames")).body!.getReader();
    for (;;) {
      const { done, value } = await reader.read();
      if (done) return;
      take(value);
    }
  } catch {
    // ended in the middle of something
  }
}

/** After the connection was lost: what was asked before is not answered any more. */
export function listenAgain() {
  const lost = [...calls.values()];
  calls.clear();
  void listen();
  for (const c of lost) c.reject("The connection to the PC was lost.");
}

if (remote) {
  const internals = {
    invoke, transformCallback, callbacks,
    unregisterCallback: (id: number) => callbacks.delete(id),
    runCallback: (id: number, data: unknown) => callbacks.get(id)?.(data),
    convertFileSrc: (path: string) => path,
    metadata: { currentWindow: { label: "main" }, currentWebview: { windowLabel: "main", label: "main" } },
  };
  Object.assign(window, {
    __TAURI_INTERNALS__: internals,
    __TAURI_EVENT_PLUGIN_INTERNALS__: { unregisterListener: (event: string, id: number) => (listeners.get(event)?.delete(id), callbacks.delete(id)) },
  });
  // WebKit has these only on https pages.
  if (!navigator.clipboard) Object.defineProperty(navigator, "clipboard", { value: { writeText: async (copy: string) => tell({ copy }) } });
  crypto.randomUUID ??= () => {
    const hex = [...crypto.getRandomValues(new Uint8Array(16))].map((b, i) => (i === 6 ? (b & 15) | 64 : i === 8 ? (b & 63) | 128 : b).toString(16).padStart(2, "0")).join("");
    return hex.replace(/^(.{8})(.{4})(.{4})(.{4})/, "$1-$2-$3-$4-") as ReturnType<Crypto["randomUUID"]>;
  };
  document.body.classList.add("remote");
  void listen();
}
