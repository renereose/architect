import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { message, open } from "@tauri-apps/plugin-dialog";
import { type App, type Tab, type View, app, tabNames } from "./app";
import { architecture } from "./architecture";
import { editTask, isDragging, tasks } from "./board";
import { browser } from "./browser";
import { code, openFile } from "./code";
import { addCommands } from "./commands";
import { decisions } from "./decisions";
import { type Project, type Task, blockers, isOpen, ref } from "./model";
import { overview } from "./overview";
import { runs } from "./runs";
import { runtime } from "./runtime";
import { loadSettings, setting } from "./settings";
import { skills } from "./skills";
import { storage } from "./storage";
import * as terminals from "./terminals";
import { button, confirm, count, element, fail, find, run } from "./ui";

const views: Record<Tab, View> = {
  Overview: overview,
  Tasks: tasks,
  Sessions: { show: (p) => terminals.render(p, render), hide: () => terminals.render(null, render), badge: (p) => terminals.all(p.id).length },
  Code: code,
  Browser: browser,
  "Agent runs": runs,
  "Skills & agents": skills,
  Decisions: decisions,
  Runtime: runtime,
  Architecture: architecture,
  Disk: storage,
};
const hosts = Object.fromEntries(
  tabNames.map((name) => {
    const host = name === "Sessions" ? find("#terminals") : element("section", "", "host");
    host.dataset.tab = name;
    host.hidden = true;
    if (!host.isConnected) find("main").append(host);
    return [name, host];
  }),
) as Record<Tab, HTMLElement>;

const header = find("#header");
const page = find("#page");
const add = find<HTMLButtonElement>("#add");
const rename = find<HTMLDialogElement>("#rename");

let projects: Project[] = [];
let selected = localStorage.getItem("selected");
let tab: Tab = "Tasks";
let shown: Tab | null = null;
/** Whether Claude Code reports to Architect in a project's folder, once known. */
const connected = new Map<string, boolean>();

const current = () => projects.find((p) => p.id === selected);

function select(id: string, to: Tab = tab) {
  selected = id;
  tab = to;
  localStorage.setItem("selected", id);
  render();
}

function render() {
  const p = current() ?? projects[0];
  selected = p?.id ?? null; // so moving the first project does not select another one
  const focused = (document.activeElement as HTMLElement | null)?.dataset.key;
  sidebar(p);
  page.hidden = !!p;
  if (!p) {
    header.replaceChildren();
    leave();
    page.replaceChildren(element("h2", "No projects yet"), element("p", "Add a folder to start."));
    return;
  }
  if (!connected.has(p.id)) checkConnected(p.id);
  heading(p);
  if (shown !== tab) leave();
  shown = tab;
  hosts[tab].hidden = false;
  views[tab].show(p, hosts[tab]);
  const active = document.activeElement;
  if (focused && (!active || active === document.body)) document.querySelector<HTMLElement>(`[data-key="${CSS.escape(focused)}"]`)?.focus();
}

/** Hides the tab that is shown. */
function leave() {
  if (!shown) return;
  views[shown].hide?.();
  hosts[shown].hidden = true;
  shown = null;
}

function sidebar(shown?: Project) {
  find("#projects").replaceChildren(
    ...projects.map((p) => {
      const row = button(p.name, () => select(p.id));
      row.title = p.worktree ?? p.path;
      row.dataset.key = p.id;
      if (p === shown) row.setAttribute("aria-current", "page");
      const n = p.tasks.filter(isOpen).length;
      if (n) row.append(element("small", String(n)));
      const item = element("li");
      item.append(row);
      for (const t of terminals.all(p.id)) {
        const line = button(t.name, () => (terminals.show(t), select(p.id, "Sessions")), "terminal");
        line.dataset.key = t.id;
        item.append(line);
      }
      return item;
    }),
  );
}

function heading(p: Project) {
  const tabs = element("div", "", "tabs");
  for (const name of tabNames) {
    const n = views[name].badge?.(p) ?? 0;
    const b = button(n ? `${name} ${n}` : name, () => select(p.id, name));
    b.dataset.key = `tab-${name}`;
    if (name === tab) b.setAttribute("aria-current", "true");
    tabs.append(b);
  }

  const menu = element("details", "", "menu");
  const items = element("div");
  const item = (label: string, action: () => unknown, disabled = false) => {
    const b = button(label, () => ((menu.open = false), action()));
    b.disabled = disabled;
    items.append(b);
  };
  const i = projects.indexOf(p);
  if (connected.get(p.id)) item("Disconnect from Claude Code", () => connect(p, false));
  item("Rename…", () => askName(p));
  item("Move up", () => change("move_project", { id: p.id, step: -1 }), i === 0);
  item("Move down", () => change("move_project", { id: p.id, step: 1 }), i === projects.length - 1);
  item("Remove…", () => remove(p));
  menu.append(element("summary", "Project"), items);

  const title = element("div", "", "name");
  title.append(element("h2", p.name), element("small", p.worktree ?? p.path));
  header.replaceChildren(title, tabs, element("span", "", "space"));
  if (connected.get(p.id) === false) header.append(button("Connect Claude Code…", () => askConnect(p)));
  header.append(button("New task", () => editTask(p, null, app), "primary"), menu);
}

// MARK: changes

async function reload() {
  projects = await invoke<Project[]>("projects");
  render();
}

/** Runs a command that changes the projects, and shows what they are now. Undefined when it failed. */
async function change<T>(command: string, args: Record<string, unknown>) {
  const result = await run<T>(command, args);
  await reload();
  return result;
}

Object.assign(app, {
  projects: () => projects,
  current,
  select,
  redraw: render,
  change,
  send,
  openFile(p, path, line) {
    select(p.id, "Code");
    openFile(p.id, path, line);
  },
  async runInTerminal(p, name, line) {
    select(p.id, "Sessions");
    const t = await terminals.open(p, name);
    if (t) await invoke("write_terminal", { id: t.id, data: `${line}\r` });
    render();
  },
  hasTerminal: (id) => !!terminals.get(id),
  showTerminal(id) {
    const t = terminals.get(id);
    if (!t) return;
    terminals.show(t);
    select(t.project, "Sessions");
  },
} satisfies App);

/** Starts Claude on a task in a terminal of its own. */
async function send(p: Project, t: Task) {
  const open = blockers(p, t);
  const blocked = `It is blocked by ${open.map((b) => ref(p, b)).join(", ")}, which ${open.length === 1 ? "is" : "are"} not done.`;
  if (open.length && !(await confirm(`Send ${ref(p, t)} to dev?`, blocked, "Send anyway"))) return;
  // Claude reads the task from the board, so it has to be able to.
  if (!(await invoke<boolean>("is_connected", { id: p.id })) && !(await askConnect(p))) return;
  select(p.id, "Sessions");
  await terminals.open(p, `${ref(p, t)} ${t.title}`, t.id);
  await reload();
}

// MARK: Claude Code

async function checkConnected(id: string) {
  connected.set(id, true); // until known, so that it is asked once and no button flashes up
  connected.set(id, await invoke<boolean>("is_connected", { id }).catch(() => true));
  render();
}

async function connect(p: Project, on: boolean): Promise<boolean> {
  const done = (await run("set_connected", { id: p.id, on })) !== undefined;
  connected.delete(p.id);
  render();
  return done;
}

async function askConnect(p: Project): Promise<boolean> {
  const yes = await confirm(
    `Connect ${p.name} to Claude Code?`,
    "Claude can then read and update this board. This adds Architect's hooks and tool permission to .claude\\settings.local.json in the project, and its MCP server to Claude Code for this folder. You can disconnect it again.",
    "Connect",
  );
  return yes && connect(p, true);
}

// MARK: projects

function askName(p: Project) {
  const input = rename.querySelector("input")!;
  input.value = p.name;
  rename.returnValue = "";
  rename.onclose = () => {
    if (rename.returnValue === "ok") change("rename_project", { id: p.id, name: input.value });
  };
  rename.showModal();
  input.select();
}

async function remove(p: Project) {
  const running = terminals.all(p.id).length;
  const lost = [p.tasks.length && count(p.tasks.length, "task"), p.decisions.length && count(p.decisions.length, "decision")]
    .filter(Boolean)
    .join(" and ");
  const warning = [
    lost && `This deletes its ${lost}. That can't be undone.`,
    running && `${count(running, "running terminal")} will be stopped.`,
    "The folder itself is not touched.",
  ];
  if (!(await confirm(`Remove ${p.name}?`, warning.filter(Boolean).join(" "), "Remove"))) return;
  terminals.closeAll(p.id);
  await change("remove_project", { id: p.id });
}

add.onclick = async () => {
  const path = await open({ directory: true, title: "Add a project folder" });
  if (!path) return;
  const known = projects.length;
  const id = await change<string>("add_project", { path });
  if (!id) return;
  select(id, "Tasks");
  const p = current()!;
  if (projects.length > known && !(await invoke<boolean>("is_connected", { id }))) await askConnect(p);
};

for (const cancel of document.querySelectorAll<HTMLElement>("dialog .cancel")) cancel.onclick = () => cancel.closest("dialog")!.close();

// MARK: the window

// Reloading the page would lose the terminals, and the web view's own menu offers it.
addEventListener("keydown", (e) => {
  if (e.key === "F5" || (e.ctrlKey && e.key.toLowerCase() === "r")) e.preventDefault();
});
addEventListener("contextmenu", (e) => {
  if (!(e.target as Element).closest("input, textarea")) e.preventDefault();
});
document.addEventListener("click", (e) => {
  for (const menu of document.querySelectorAll<HTMLDetailsElement>("details.menu[open]")) {
    if (!menu.contains(e.target as Node)) menu.open = false;
  }
});

/** Set while quitting with "Quit and Stop All Terminals". */
let stopping = false;
addCommands({ id: "app.quitAll", title: "Quit and Stop All Terminals", run: () => ((stopping = true), getCurrentWindow().close()) });
getCurrentWindow().onCloseRequested(async (event) => {
  const n = terminals.all().length;
  const ends = stopping || !setting("general.quitKeepsTerminals", true);
  if (n && ends && !(await confirm("Quit Architect?", `${count(n, "terminal")} will be closed, and what runs in ${n === 1 ? "it" : "them"} is stopped.`, "Quit"))) {
    stopping = false;
    return event.preventDefault();
  }
  if (stopping) await run("stop_terminals"); // the setting is followed in main.rs
});

try {
  await loadSettings();
  await reload();
  await listen<string>("terminal-ended", (e) => (terminals.ended(e.payload), render()));
  // An agent changed something. Not while a card is dragged: that would take it out of the owner's hand.
  await listen("changed", () => {
    if (!isDragging()) reload().catch(fail);
  });
  await terminals.restore(projects).then(render, fail);
  const aside = await invoke<string | null>("set_aside");
  if (aside) {
    await message(`projects.json could not be read. It was kept as ${aside}, and Architect started empty.`, { title: "Architect", kind: "warning" });
  }
} catch (error) {
  add.disabled = true;
  page.replaceChildren(element("h2", "Architect can't start"), element("p", String(error)));
}
