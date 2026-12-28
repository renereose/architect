/** The Sessions tab: a project's terminals as panes with tabs (panes-layout.ts), and what Claude does in them. */
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { app } from "./app";
import { addCommands } from "./commands";
import type { Project } from "./model";
import { drawOn } from "./output";
import * as tree from "./panes-layout";
import { remote } from "./remote";
import { forget, remember, resumeList } from "./resume";
import { onSettings, setSetting, setting } from "./settings";
import type { IconName } from "./icons";
import { button, confirm, element, emptyState, fail, find, iconButton } from "./ui";
import { onTheme } from "./theme";
import { type Screen, screen } from "./xterm";
import "./terminals.css";

interface Pane extends Screen {
  id: string;
  project: string;
  name: string;
  /** Running since before this window: it is attached when first shown. */
  detached?: boolean;
  /** Shown by another window, on this PC or a paired Mac, until the owner takes it back here. */
  taken?: HTMLElement;
  wired?: boolean;
}

const host = find("#terminals");
const root = element("div", "", "t-panes");
const empty = element("div", "", "t-empty");
const views = element("div");
const chrome = element("div");
root.append(views, chrome);
host.append(empty, root);

let panes: Pane[] = [];
/** The focused terminal of each project. */
const focused = new Map<string, string>();
const zoomed = new Set<string>();
/** Ones that ended before the window heard their id. */
const early = new Set<string>();
/** What the hooks said of each terminal; `seen` is false until a finished turn has been in view. */
const work = new Map<string, { status: string; seen: boolean }>();
let project: Project | null = null;
let redraw: () => unknown = () => {};
let onWork: () => unknown = () => {};
let drawn = "";
let takeFocus = false;
let dragging = false;
/** Before the running terminals are known, a layout without them must not be saved over the owner's. */
let restored = false;

export const all = (of?: string) => panes.filter((p) => !of || p.project === of);
export const get = (id: string) => panes.find((p) => p.id === id);
export const show = (pane: { id: string; project: string }) => {
  focused.set(pane.project, pane.id);
  takeFocus = true;
};
/** Runs `f` when the status of a terminal changed. */
export const onChange = (f: () => unknown) => (onWork = f);

// MARK: layout

const layoutKey = (id: string) => `layout:${id}`;
function load(id: string) {
  try {
    return tree.parse(JSON.parse(localStorage.getItem(layoutKey(id)) ?? "null"));
  } catch {
    return null;
  }
}
const save = (id: string, t: tree.Node | null) => localStorage.setItem(layoutKey(id), JSON.stringify(t));

/** The saved layout with exactly the project's terminals in it, the focused one shown. */
function current(id: string) {
  const mine = all(id);
  let t = tree.prune(load(id), new Set(mine.map((p) => p.id)));
  const there = new Set(tree.ids(t));
  for (const p of mine) if (!there.has(p.id)) t = tree.addTab(t, focused.get(id), p.id);
  const at = focused.get(id);
  if (!at || !mine.some((p) => p.id === at)) {
    const first = tree.leaves(t)[0]?.active;
    if (first) focused.set(id, first);
  } else if (t) t = tree.activate(t, at);
  if (restored) save(id, t);
  return t;
}

function change(f: (t: tree.Node, at: string) => tree.Node) {
  if (!project) return;
  const t = current(project.id);
  const at = focused.get(project.id);
  if (!t || !at) return;
  save(project.id, f(t, at));
  takeFocus = true;
  redraw();
}

// MARK: terminals

function wire(pane: Pane) {
  const { id, term } = pane;
  invoke("resize_terminal", { id, cols: term.cols, rows: term.rows });
  if (pane.wired) return;
  pane.wired = true;
  term.onData((data) => {
    // No hook says the owner answered, so typing does.
    if (work.get(id)?.status === "needsInput") {
      work.set(id, { status: "working", seen: true });
      onWork();
    }
    if (!pane.taken) invoke("write_terminal", { id, data });
  });
  term.onResize(({ cols, rows }) => pane.taken || invoke("resize_terminal", { id, cols, rows }));
  pane.view.addEventListener("focusin", () => {
    focused.set(pane.project, id);
    for (const f of chrome.querySelectorAll<HTMLElement>(".t-frame")) f.classList.toggle("focused", !!f.querySelector(`[data-key="pane-${id}"]`));
    seen(id);
  });
  observer.observe(pane.view);
}

const observer = new ResizeObserver((entries) => {
  for (const e of entries) panes.find((p) => p.view === e.target)?.fit();
});

const freeName = (of: string) => {
  let n = 1;
  while (all(of).some((p) => p.name === `Terminal ${n}`)) n++;
  return `Terminal ${n}`;
};

/**
 * Opens a terminal in the project, with Claude on a task in it when one is given: in the focused pane, or beside or
 * below it, as `terminal.newPlacement` says unless `place` does.
 */
export async function open(p: Project, name: string, task?: string, place?: "here" | "right" | "bottom"): Promise<Pane | undefined> {
  const pane: Pane = { ...screen(p.id), id: "", project: p.id, name };
  // On screen over the others while it is being opened, so that it has a size.
  Object.assign(pane.view.style, { left: "0", top: "0", width: "100%", height: "100%", zIndex: "1" });
  views.append(pane.view);
  host.hidden = root.hidden = false;
  empty.hidden = true;
  pane.mount();
  pane.fit();
  const anchor = focused.get(p.id);
  opening++;
  try {
    const { cols, rows } = pane.term;
    pane.id = await invoke<string>("open_terminal", { project: p.id, task: task ?? null, name, cols, rows, output: drawOn(pane.term, () => taken(pane)) });
    pane.view.style.zIndex = "";
    wire(pane);
    const chosen = setting<string>("terminal.newPlacement", "here");
    const where = place ?? (chosen === "right" ? "right" : chosen === "below" ? "bottom" : "here");
    const t = tree.prune(load(p.id), new Set(all(p.id).map((o) => o.id)));
    panes.push(pane);
    save(p.id, where === "here" ? tree.addTab(t, anchor, pane.id) : tree.split(t, anchor, pane.id, where));
    zoomed.delete(p.id);
    show(pane);
    if (early.delete(pane.id)) ended(pane.id);
    return pane;
  } catch (error) {
    pane.term.dispose();
    pane.view.remove();
    drawn = "";
    await fail(error);
  } finally {
    opening--;
    if (!opening && missed) sync();
  }
}

// MARK: more than one window

/** While this window opens one itself, it does not know its id yet. */
let opening = 0;
let missed = false;

/** Another window opened or renamed a terminal. */
async function sync() {
  if (opening) return void (missed = true);
  missed = false;
  const running = await invoke<Running[]>("list_terminals").catch(() => []);
  if (opening) return void (missed = true);
  for (const t of running) {
    const pane = get(t.id);
    if (pane && t.name) pane.name = t.name;
  }
  adopt(running, app.projects(), true);
  redraw();
}
listen("terminals", sync);

/** Another window shows this terminal now: a terminal has one size and one keyboard. */
function taken(pane: Pane) {
  if (pane.taken || !get(pane.id)) return;
  pane.taken = element("div", "", "t-taken");
  pane.taken.append(element("p", "Another window of Architect shows this terminal."), button("Show here", () => takeBack(pane), "primary"));
  pane.view.append(pane.taken);
}

function takeBack(pane: Pane) {
  pane.taken?.remove();
  pane.taken = undefined;
  pane.detached = true;
  pane.term.reset(); // its last output comes again
  redraw();
  if (inView(pane)) pane.term.focus();
}

// The window that showed these is gone, so they come back by themselves.
listen<string[]>("terminals-free", ({ payload }) => {
  for (const pane of panes) if (pane.taken && payload.includes(pane.id)) takeBack(pane);
});

/** The connection from the Mac was lost and is there again: this window's terminals went on without it. */
export async function again() {
  const running = await invoke<Running[]>("list_terminals");
  for (const p of [...panes]) {
    if (!running.some((t) => t.id === p.id)) ended(p.id);
    else if (!p.taken && !p.detached) {
      p.detached = true;
      p.term.reset();
    }
  }
  for (const [id, status] of Object.entries(await invoke<Record<string, string>>("work_statuses"))) {
    if (get(id) && work.get(id)?.status !== status) work.set(id, { status, seen: false });
  }
  adopt(running, app.projects());
}

/** A new terminal in the shown project. */
async function add(p: Project, place?: "here" | "right" | "bottom") {
  await open(p, freeName(p.id), undefined, place);
  redraw();
}

type Running = { id: string; project: string; name: string };

/**
 * The terminals that kept running while the app was closed, and the hooks of projects connected by an earlier version.
 * One of a project that is not here is left alone: projects.json may only have been unreadable.
 */
export async function restore(projects: Project[]) {
  for (const p of projects) invoke("update_hooks", { id: p.id }).catch(() => {});
  adopt(await invoke<Running[]>("list_terminals"), projects);
  // What was said of them before this window was there; what finished then counts as seen.
  for (const [id, status] of Object.entries(await invoke<Record<string, string>>("work_statuses"))) {
    if (get(id) && !work.has(id)) work.set(id, { status, seen: true });
  }
  restored = true;
}

/** `elsewhere`: another window just opened them and shows them, so they are only taken from it by a click. */
function adopt(running: Running[], projects: Project[], elsewhere = false) {
  for (const t of running) {
    if (get(t.id) || !projects.some((p) => p.id === t.project)) continue;
    const pane: Pane = { ...screen(t.project), id: t.id, project: t.project, name: t.name || freeName(t.project), detached: true };
    pane.view.hidden = true;
    views.append(pane.view);
    panes.push(pane);
    if (elsewhere) taken(pane);
  }
}

// Nothing tells of the end of one that was not shown yet.
addEventListener("focus", async () => {
  if (!panes.some((p) => p.detached)) return;
  const running = await invoke<Running[]>("list_terminals").catch(() => null);
  const gone = running && panes.filter((p) => p.detached && !running.some((t) => t.id === p.id));
  if (!gone?.length) return;
  for (const p of gone) ended(p.id);
  redraw();
});

/** Puts it on the page; one from before this window is attached at the size it then has. */
function mount(pane: Pane) {
  pane.mount();
  pane.fit();
  if (!pane.detached || pane.taken) return;
  pane.detached = false;
  const { cols, rows } = pane.term;
  invoke("attach_terminal", { id: pane.id, cols, rows, output: drawOn(pane.term, () => taken(pane)) }).then(
    () => wire(pane),
    (error) => (ended(pane.id), redraw(), fail(error)),
  );
}

/** Its shell has ended. */
export function ended(id: string) {
  const pane = get(id);
  if (!pane) return void early.add(id);
  observer.unobserve(pane.view);
  pane.term.dispose();
  pane.view.remove();
  panes = panes.filter((p) => p !== pane);
  work.delete(id);
  save(pane.project, tree.without(load(pane.project), id));
}

export async function close(pane: { id: string; name: string }) {
  if (setting("general.confirmCloseRunning", false) && !(await confirm(`End ${pane.name}?`, "What runs in it is stopped.", "End Terminal"))) return;
  forget(pane.id); // ended on purpose, so it is not offered for resuming
  invoke("close_terminal", { id: pane.id });
}

/** Closes a project's terminals without asking. */
export const closeAll = (of: string) =>
  all(of).forEach((p) => {
    forget(p.id);
    invoke("close_terminal", { id: p.id });
  });

const renaming = element("dialog", "", "t-rename");
renaming.innerHTML = `<form method="dialog"><h2>Rename terminal</h2><input aria-label="Name" required />
  <menu><button type="button">Cancel</button><button class="primary" value="ok">Rename</button></menu></form>`;
document.body.append(renaming);
function rename(pane: Pane) {
  const input = renaming.querySelector("input")!;
  renaming.querySelector<HTMLButtonElement>("button[type=button]")!.onclick = () => renaming.close();
  input.value = pane.name;
  renaming.returnValue = "";
  renaming.onclose = () => {
    const name = input.value.trim();
    if (renaming.returnValue !== "ok" || !name) return;
    pane.name = name;
    invoke("rename_terminal", { id: pane.id, name }).catch(fail);
    redraw();
  };
  renaming.showModal();
  input.select();
}

const resuming = element("dialog", "", "t-resuming");
resuming.setAttribute("aria-label", "Resume a Claude session");
document.body.append(resuming);
function showResume(p: Project) {
  const done = () => resuming.close();
  resuming.replaceChildren(resumeList(p, (id) => !!get(id), done), button("Close", done));
  resuming.showModal();
}

// MARK: work status

const marks: Record<string, [string, string]> = {
  working: ["", "Claude is working"],
  needsInput: ["!", "Claude is waiting for your answer"],
  done: ["●", "Claude finished, not looked at yet"],
  idle: ["○", "Claude is waiting for a prompt"],
  exited: ["×", "Claude exited"],
};
const labels: Record<string, string> = { working: "Working", needsInput: "Needs input", done: "Ready", idle: "Ready", exited: "Exited" };
/** In rising urgency: a project shows its most urgent one. */
const urgency = ["idle", "working", "exited", "done", "needsInput"];

function kind(id: string) {
  const w = work.get(id);
  if (!w) return;
  if (w.status === "ready") return w.seen ? "idle" : "done";
  return w.status === "exited" && w.seen ? undefined : w.status;
}

export const kindOf = (id: string) => kind(id);
export const focusedIn = (of: string) => focused.get(of);
/** The small icon of what runs in a terminal (Terminal/PromptTile.swift). */
export function tile(id: string) {
  const k = kind(id);
  const e = element("span", k ? "✱" : ">_", `tile${k ? " claude" : ""}${k === "needsInput" || k === "done" ? ` ${k}` : ""}`);
  e.setAttribute("aria-hidden", "true");
  return e;
}

function glyph(kind: string | undefined, label = kind && marks[kind][1]) {
  if (!kind) return "";
  const e = element("span", marks[kind][0], `work ${kind}`);
  e.title = label!;
  e.setAttribute("role", "img");
  e.setAttribute("aria-label", label!);
  return e;
}

/** The mark of a terminal, or nothing. */
export const mark = (id: string) => glyph(kind(id));

/** What Claude does in a project's terminals, the most urgent first. */
export const kindsOf = (of: string) => all(of).flatMap((p) => kind(p.id) ?? []).sort((a, b) => urgency.indexOf(b) - urgency.indexOf(a));

/** The most urgent mark among a project's terminals. */
export function projectMark(of: string) {
  const kinds = kindsOf(of);
  const top = kinds[0];
  const asking = kinds.filter((k) => k === "needsInput").length;
  return glyph(top, asking > 1 ? `${asking} Claude sessions are waiting for your answer` : undefined);
}

/** On screen, with the window in front. */
const inView = (pane: Pane) => !host.hidden && !pane.view.hidden && pane.project === project?.id && document.hasFocus();

function seen(id: string) {
  const w = work.get(id);
  if (!w || w.seen) return;
  w.seen = true;
  onWork();
}

listen<{ terminal: string; status: string; event: string; session: string; reason: string }>("work-status", ({ payload: e }) => {
  const pane = get(e.terminal);
  if (!pane) return;
  work.set(pane.id, { status: e.status, seen: inView(pane) });
  // "other" is also what a session says when its terminal is torn down, which is when it should be resumable.
  if (e.event !== "SessionEnd") remember({ terminal: pane.id, session: e.session, project: pane.project, name: pane.name });
  else if (e.reason !== "other") forget(pane.id);
  const text = e.event === "Stop" ? "Claude finished." : e.event === "Notification" ? "Claude is waiting for your answer." : null;
  const wanted = e.event === "Stop" ? "notifications.claudeFinished" : "notifications.claudeNeedsInput";
  if (text && !inView(pane) && setting(wanted, true)) {
    const title = app.projects().find((p) => p.id === pane.project)?.name ?? "Architect";
    invoke("notify", { project: pane.project, title, body: `${pane.name}: ${text}`, sound: setting("notifications.sound", true) }).catch(() => {});
  }
  onWork();
});
addEventListener("focus", () => {
  for (const p of panes) if (inView(p)) seen(p.id);
});

// MARK: drawing

/** A share of the room as CSS, with `add` pixels. */
const at = (share: number, add = 0) => `calc(${share * 100}% + ${add}px)`;
const place = (e: HTMLElement, r: tree.Rect, top = 0) =>
  Object.assign(e.style, { left: at(r.x, 3), top: at(r.y, 3 + top), width: at(r.w, -6), height: at(r.h, -6 - top) });
const HEADER = 34;

/** A tab dragged onto a pane: among its tabs, or with an edge as a pane of its own there. */
function drag(start: PointerEvent, id: string, frames: [tree.Leaf, HTMLElement][]) {
  if (start.button !== 0) return;
  const hint = element("div", "", "t-drop");
  let to: { target: string; edge?: tree.Edge } | undefined;
  const move = (e: PointerEvent) => {
    if (!dragging && Math.hypot(e.clientX - start.clientX, e.clientY - start.clientY) < 6) return;
    dragging = true;
    to = undefined;
    hint.remove();
    for (const [leaf, frame] of frames) {
      const r = frame.getBoundingClientRect();
      const x = (e.clientX - r.left) / r.width;
      const y = (e.clientY - r.top) / r.height;
      if (x < 0 || x > 1 || y < 0 || y > 1) continue;
      const sides: [tree.Edge, number][] = [["left", x], ["right", 1 - x], ["top", y], ["bottom", 1 - y]];
      const [side, distance] = sides.sort((a, b) => a[1] - b[1])[0];
      const edge = e.clientY - r.top > HEADER && distance < 0.3 ? side : undefined;
      to = { target: leaf.active, edge };
      const half = edge === "left" || edge === "right" ? { width: "50%" } : { height: "50%" };
      Object.assign(hint.style, edge ? { inset: "0", [{ left: "right", right: "left", top: "bottom", bottom: "top" }[edge]]: "auto", ...half } : { inset: "0" });
      frame.append(hint);
    }
  };
  const up = () => {
    removeEventListener("pointermove", move);
    removeEventListener("pointerup", up);
    removeEventListener("pointercancel", up);
    hint.remove();
    const dragged = dragging;
    dragging = false;
    if (!dragged) return;
    draw(); // what changed while it was dragged
    if (to) {
      focused.set(project!.id, id);
      change((t) => tree.move(t, id, to!.target, to!.edge));
    }
  };
  addEventListener("pointermove", move);
  addEventListener("pointerup", up);
  addEventListener("pointercancel", up);
}

function divider(p: Project, g: tree.Gap) {
  const d = element("div", "", `t-divider ${g.row ? "row" : "stack"}`);
  d.tabIndex = 0;
  d.dataset.key = `gap-${g.path.join("-")}-${g.index}`;
  d.setAttribute("role", "separator");
  d.setAttribute("aria-orientation", g.row ? "vertical" : "horizontal");
  d.setAttribute("aria-label", "Resize panes");
  d.setAttribute("aria-valuenow", String(Math.round(((g.at - g.from) / (g.to - g.from)) * 100)));
  Object.assign(
    d.style,
    g.row ? { left: at(g.at, -4), top: at(g.in.y), height: at(g.in.h), width: "8px" } : { top: at(g.at, -4), left: at(g.in.x), width: at(g.in.w), height: "8px" },
  );
  const size = (first: number) => {
    const t = current(p.id);
    if (!t) return;
    save(p.id, tree.resize(t, g.path, g.index, Math.min(0.9, Math.max(0.1, first))));
    draw();
  };
  d.onkeydown = (e) => {
    const step = { [g.row ? "ArrowLeft" : "ArrowUp"]: -0.05, [g.row ? "ArrowRight" : "ArrowDown"]: 0.05 }[e.key];
    if (!step) return;
    e.preventDefault();
    size((g.at - g.from) / (g.to - g.from) + step);
  };
  d.onpointerdown = (down) => {
    down.preventDefault();
    const move = (e: PointerEvent) => {
      const r = root.getBoundingClientRect();
      const where = g.row ? (e.clientX - r.left) / r.width : (e.clientY - r.top) / r.height;
      size((where - g.from) / (g.to - g.from));
    };
    const up = () => {
      removeEventListener("pointermove", move);
      removeEventListener("pointerup", up);
      removeEventListener("pointercancel", up);
    };
    addEventListener("pointermove", move);
    addEventListener("pointerup", up);
    addEventListener("pointercancel", up);
  };
  return d;
}

const tool = (name: IconName, label: string, action: () => unknown) => {
  const b = iconButton(name, label, action);
  b.dataset.key = `tool-${label}`;
  return b;
};

function draw() {
  const p = project!;
  const t = current(p.id);
  root.hidden = !t;
  empty.hidden = !!t;
  if (!t) {
    for (const o of panes) o.view.hidden = true;
    chrome.replaceChildren();
    // Once per project, so that the list is not read again at every change.
    if (empty.dataset.project !== p.id || drawn !== "") {
      empty.dataset.project = p.id;
      empty.replaceChildren(emptyState("terminal", "No terminal open in this project.", ["New Terminal", () => add(p)]), resumeList(p, (id) => !!get(id)));
      drawn = "";
    }
    return;
  }
  delete empty.dataset.project;
  const zoom = zoomed.has(p.id) && tree.leafOf(t, focused.get(p.id)!);
  const { panes: rects, gaps } = zoom ? { panes: [{ leaf: zoom, rect: { x: 0, y: 0, w: 1, h: 1 } }], gaps: [] } : tree.layout(t);

  // The views stay where they are in the page and are only placed and hidden, so none is ever made anew.
  const shown = new Map(rects.map((r) => [r.leaf.active, r.rect]));
  for (const o of panes) {
    const rect = shown.get(o.id);
    o.view.hidden = !rect;
    if (rect) place(o.view, rect, HEADER);
  }
  for (const id of shown.keys()) mount(get(id)!);
  for (const id of shown.keys()) if (inView(get(id)!)) seen(id);

  const now = JSON.stringify([p.id, t, !!zoom, all(p.id).map((o) => [o.name, kind(o.id)])]);
  if (now !== drawn && !dragging) { // the panes being dragged over stay
    drawn = now;
    const key = (document.activeElement as HTMLElement | null)?.dataset.key;
    const frames: [tree.Leaf, HTMLElement][] = [];
    chrome.replaceChildren(
      ...rects.map(({ leaf, rect }) => {
        const frame = element("div", "", "t-frame");
        place(frame, rect);
        const bar = element("div", "", "t-bar");
        const tabs = element("div", "", "t-tabs");
        for (const id of leaf.tabs) {
          const o = get(id)!;
          const tab = element("span", "", "t-tab");
          const pick = button("", () => {
            show(o);
            redraw();
          }, "pick");
          const status = kind(id);
          pick.append(tile(id), element("span", o.name), mark(id));
          if (status && id === leaf.active) pick.append(element("span", labels[status], `work-label ${status}`));
          pick.dataset.key = `pane-${id}`;
          pick.title = `${o.name}\nDouble-click to rename, drag to another pane.`;
          if (id === leaf.active) pick.setAttribute("aria-current", "true");
          pick.ondblclick = () => rename(o);
          pick.onkeydown = (e) => e.key === "F2" && rename(o);
          pick.onpointerdown = (e) => drag(e, id, frames);
          tab.append(pick, tool("close", `End ${o.name}`, () => close(o)));
          tabs.append(tab);
        }
        const here = (place: "here" | "right" | "bottom") => () => {
          focused.set(p.id, leaf.active);
          add(p, place);
        };
        bar.append(tabs, tool("plus", "New terminal", here("here")), element("span", "", "space"));
        bar.append(tool("history", "Resume a Claude session", () => showResume(p)));
        bar.append(tool("split-right", "Split right (Ctrl+Shift+D)", here("right")), tool("split-down", "Split down (Ctrl+Shift+E)", here("bottom")));
        if (zoom) bar.append(tool("unzoom", "Unzoom pane", toggleZoom));
        else if (rects.length > 1) {
          bar.append(tool("close", "Close pane; its terminals keep running", () => change((t) => tree.closePane(t, leaf.active))));
        }
        for (const b of bar.querySelectorAll<HTMLElement>("[data-key^=tool-]")) b.dataset.key += `-${leaf.tabs[0]}`;
        frame.append(bar);
        frames.push([leaf, frame]);
        return frame;
      }),
      ...gaps.map((g) => divider(p, g)),
    );
    // A narrow pane scrolls its tabs: keep the one that is shown in sight.
    for (const tab of chrome.querySelectorAll(".t-tabs [aria-current]")) tab.parentElement!.scrollIntoView({ block: "nearest", inline: "nearest" });
    if (key) chrome.querySelector<HTMLElement>(`[data-key="${CSS.escape(key)}"]`)?.focus();
  }
  const active = focused.get(p.id)!;
  for (const f of chrome.querySelectorAll<HTMLElement>(".t-frame")) f.classList.toggle("focused", !!f.querySelector(`[data-key="pane-${active}"]`));
  const idle = !document.activeElement || document.activeElement === document.body;
  if ((takeFocus || idle) && !document.querySelector("dialog[open]")) get(active)?.term.focus();
  takeFocus = false;
}

/** Shows the terminals of a project, or none of them for null. */
export function render(next: Project | null, changed: () => unknown) {
  redraw = changed;
  if (!next) {
    host.hidden = true;
    project = null;
    return;
  }
  if (host.hidden || project?.id !== next.id) takeFocus = true;
  host.hidden = false;
  project = next;
  draw();
}

onSettings(() => panes.forEach((p) => p.look()));
onTheme(() => panes.forEach((p) => p.look()));

// MARK: commands

const focusedPane = () => (project && !host.hidden ? get(focused.get(project.id) ?? "") : undefined);
const typing = () => views.contains(document.activeElement);
const count = () => (focusedPane() ? tree.leaves(current(project!.id)).length : 0);
function toggleZoom() {
  if (!project) return;
  if (!zoomed.delete(project.id)) zoomed.add(project.id);
  takeFocus = true;
  redraw();
}
function focus(id: string | undefined) {
  if (!id || !project) return;
  zoomed.delete(project.id);
  show({ id, project: project.id });
  redraw();
}
const textSize = (step: number | null) =>
  setSetting("terminal.fontSize", step === null ? null : Math.min(72, Math.max(6, Math.round(setting("terminal.fontSize", 12) + step))));

const newTerminal = async (place?: "right" | "bottom") => {
  const p = app.current();
  if (!p) return;
  app.select(p.id, "Sessions");
  await add(p, place);
};

addCommands(
  { id: "terminal.new", title: "New Terminal", keys: "ctrl+t", when: () => !!app.current(), run: () => newTerminal() },
  { id: "terminal.splitRight", title: "Split Terminal Right", keys: "ctrl+shift+d", when: () => !!app.current(), run: () => newTerminal("right") },
  { id: "terminal.splitDown", title: "Split Terminal Down", keys: "ctrl+shift+e", when: () => !!app.current(), run: () => newTerminal("bottom") },
  { id: "window.close", title: "Close Pane", keys: remote ? "ctrl+w" : "ctrl+shift+w", when: () => count() > 1, run: () => change(tree.closePane) },
  { id: "terminal.find", title: "Find in Terminal…", keys: "ctrl+f", when: typing, run: () => focusedPane()?.find() },
  { id: "terminal.clear", title: "Clear Terminal", keys: "ctrl+shift+k", when: typing, run: () => focusedPane()?.term.clear() },
  { id: "terminal.textBigger", title: "Bigger Terminal Text", keys: "ctrl+=", when: typing, run: () => textSize(1) },
  { id: "terminal.textSmaller", title: "Smaller Terminal Text", keys: "ctrl+-", when: typing, run: () => textSize(-1) },
  { id: "terminal.textReset", title: "Default Terminal Text Size", keys: "ctrl+0", when: typing, run: () => textSize(null) },
  { id: "terminal.zoom", title: "Zoom Pane", keys: "ctrl+shift+enter", when: () => count() > 1, run: toggleZoom },
  { id: "terminal.focusNext", title: "Focus Next Pane", keys: "ctrl+shift+]", when: () => count() > 1, run: () => focus(tree.next(current(project!.id), focusedPane()!.id, 1)) },
  { id: "terminal.focusPrevious", title: "Focus Previous Pane", keys: "ctrl+shift+[", when: () => count() > 1, run: () => focus(tree.next(current(project!.id), focusedPane()!.id, -1)) },
  ...(
    [
      ["left", "Left", "on the Left"],
      ["right", "Right", "on the Right"],
      ["top", "Up", "Above"],
      ["bottom", "Down", "Below"],
    ] as const
  ).flatMap(([edge, name, where]) => [
    {
      id: `terminal.focus${name}`,
      title: `Focus Pane ${where}`,
      keys: `ctrl+alt+${name.toLowerCase()}`,
      when: () => count() > 1,
      run: () => focus(tree.neighbour(current(project!.id), focusedPane()!.id, edge)),
    },
    {
      // Into the pane on that side; with none there, into a pane of its own.
      id: `terminal.move${name}`,
      title: `Move Terminal ${name}`,
      keys: `ctrl+alt+shift+${name.toLowerCase()}`,
      when: () => !!focusedPane() && all(project!.id).length > 1,
      run: () =>
        change((t, id) => {
          const to = tree.neighbour(t, id, edge);
          if (to) return tree.move(t, id, to);
          const beside = tree.leafOf(t, id)!.tabs.find((o) => o !== id);
          return beside ? tree.split(tree.without(t, id), beside, id, edge) : t;
        }),
    },
  ]),
  { id: "terminal.equalize", title: "Equalize Panes", keys: "ctrl+alt+=", when: () => count() > 1, run: () => change((t) => tree.equalize(t)) },
  { id: "terminal.rename", title: "Rename Terminal…", when: () => !!focusedPane(), run: () => rename(focusedPane()!) },
  { id: "terminal.kill", title: "Kill Terminal…", when: () => !!focusedPane(), run: () => close(focusedPane()!) },
);
