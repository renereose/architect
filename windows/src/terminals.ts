import { invoke } from "@tauri-apps/api/core";
import { FitAddon } from "@xterm/addon-fit";
import { Terminal } from "@xterm/xterm";
import "@xterm/xterm/css/xterm.css";
import type { Project } from "./model";
import { drawOn } from "./output";
import { button, confirm, element, fail, find } from "./ui";

interface Pane {
  id: string;
  project: string;
  name: string;
  term: Terminal;
  fit: FitAddon;
  view: HTMLElement;
}

const host = find("#terminals");
const tabs = element("div", "", "tabs");
const views = element("div", "", "views");
host.append(tabs, views);
let panes: Pane[] = [];
/** The terminal shown for each project. */
const shown = new Map<string, string>();
/** Ones that ended before the window heard their id. */
const early = new Set<string>();

export const all = (project?: string) => panes.filter((p) => !project || p.project === project);
export const get = (id: string) => panes.find((p) => p.id === id);
export const show = (pane: { id: string; project: string }) => shown.set(pane.project, pane.id);

/** Opens a terminal in the project, with Claude on a task in it when one is given. With `running`, shows the one with that id. */
export async function open(p: Project, name: string, task?: string, running?: string): Promise<Pane | undefined> {
  const term = new Terminal({
    fontFamily: '"Cascadia Mono", Consolas, Menlo, monospace',
    fontSize: 13,
    cursorBlink: true,
    scrollback: 10000,
    // Architect Dark in both themes: programs pick colors for a dark terminal.
    theme: {
      background: "#0d1117", foreground: "#c9ced8", cursor: "#f0a53a", selectionBackground: "#264f78",
      red: "#ff9a8a", green: "#5fd08a", yellow: "#e5c76b", blue: "#6aa9ff", magenta: "#c792ea", cyan: "#56b6c2",
      brightBlack: "#7d8590",
    },
  });
  const fit = new FitAddon();
  term.loadAddon(fit);
  // The browser copies and pastes; the terminal would send ^C and ^V to the program instead.
  term.attachCustomKeyEventHandler((e) => {
    if (!e.ctrlKey || e.altKey) return true;
    return !(e.key.toLowerCase() === "v" || (e.key.toLowerCase() === "c" && term.hasSelection()));
  });
  const view = element("div", "", "view");
  views.append(view);
  host.hidden = false; // so that it has a size
  for (const v of views.children) (v as HTMLElement).hidden = v !== view;
  term.open(view);
  fit.fit();

  const size = { cols: term.cols, rows: term.rows, output: drawOn(term) };
  try {
    const id = running ?? (await invoke<string>("open_terminal", { project: p.id, task: task ?? null, name, ...size }));
    if (running) await invoke("attach_terminal", { id, ...size });
    term.onData((data) => invoke("write_terminal", { id, data }));
    term.onResize(({ cols, rows }) => invoke("resize_terminal", { id, cols, rows }));
    const pane = { id, project: p.id, name, term, fit, view };
    panes.push(pane);
    show(pane);
    if (early.delete(id)) ended(id);
    return pane;
  } catch (error) {
    term.dispose();
    view.remove();
    await fail(error);
  }
}

/** Shows the terminals that kept running while the app was closed. One of a project that is not here is left alone: projects.json may only have been unreadable. */
export async function restore(projects: Project[]) {
  const hidden = host.hidden;
  for (const t of await invoke<{ id: string; project: string; name: string }[]>("list_terminals")) {
    const project = projects.find((p) => p.id === t.project);
    if (project && !get(t.id)) await open(project, t.name, undefined, t.id);
  }
  host.hidden = hidden;
}

/** Its shell has ended. */
export function ended(id: string) {
  const pane = get(id);
  if (!pane) return void early.add(id);
  pane.term.dispose();
  pane.view.remove();
  panes = panes.filter((p) => p !== pane);
}

export async function close(pane: Pane) {
  if (await confirm(`Close ${pane.name}?`, "What runs in it is stopped.", "Close")) invoke("close_terminal", { id: pane.id });
}

/** Closes a project's terminals without asking. */
export const closeAll = (project: string) => all(project).forEach((p) => invoke("close_terminal", { id: p.id }));

/** Shows the terminals of a project, or none of them for null. */
export function render(project: Project | null, changed: () => unknown) {
  host.hidden = !project;
  if (!project) return;
  const mine = all(project.id);
  const current = mine.find((p) => p.id === shown.get(project.id)) ?? mine[mine.length - 1];
  const add = async () => {
    await open(project, `Terminal ${mine.length + 1}`);
    changed();
  };
  tabs.replaceChildren(
    ...mine.map((p) => {
      const tab = element("span", "", "tab");
      const pick = button(p.name, () => (show(p), changed()));
      if (p === current) pick.setAttribute("aria-current", "true");
      const x = button("×", () => close(p));
      x.setAttribute("aria-label", `Close ${p.name}`);
      tab.append(pick, x);
      return tab;
    }),
    button("New terminal", add),
  );
  for (const p of panes) p.view.hidden = p !== current;
  if (current) {
    current.fit.fit();
    if (!document.querySelector("dialog[open]")) current.term.focus();
  }
}

new ResizeObserver(() => {
  if (!host.hidden) panes.find((p) => !p.view.hidden)?.fit.fit();
}).observe(views);
