import { type Moving, busy, listenAgain, remote, tell } from "./remote"; // first: the others need what it sets up
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { message, open } from "@tauri-apps/plugin-dialog";
import { type App, type Tab, type View, app, tabNames } from "./app";
import { architecture } from "./architecture";
import { editTask, isDragging, tasks } from "./board";
import { branchMenu } from "./branch";
import { browser } from "./browser";
import { code, hasUnsaved, openFile } from "./code";
import { type Place, addCommands, allowed, commandFor, commands, pressed } from "./commands";
import { decisions } from "./decisions";
import { type Project, type Task, blockers, isOpen, ref } from "./model";
import { overview } from "./overview";
import { openPalette, runCommand } from "./palette";
import { loadPlugins, onPlugins, openPanel, panelView, pluginTabs, projectsChanged, setupPlugins } from "./plugins";
import { exportSetup } from "./plugins-settings";
import { remoteState } from "./remote-settings";
import { runs } from "./runs";
import { runtime } from "./runtime";
import { loadSettings, onSettings, setting } from "./settings";
import { tabIds } from "./settings-list.ts";
import { openSettings } from "./settings-window";
import { checkForUpdates, setupSidebar, toggleSidebar } from "./shell";
import { skills } from "./skills";
import { openStorage, storage } from "./storage";
import { tabBar } from "./tabbar";
import * as terminals from "./terminals";
import { select as selectTheme, themes } from "./theme";
import { button, confirm, count, element, fail, find, iconButton, run } from "./ui";
import { popup } from "./code-ui";
import { icon } from "./icons";

const views: Record<(typeof tabNames)[number], View> = {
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
) as Record<string, HTMLElement>;
/** The tabs of plugins share a host. */
const panelHost = element("section", "", "host");
panelHost.hidden = true;
find("main").append(panelHost);
const viewOf = (t: Tab): View => views[t as keyof typeof views] ?? panelView(t);
const hostOf = (t: Tab) => hosts[t] ?? panelHost;

const header = find("#header");
const page = find("#page");
const rename = find<HTMLDialogElement>("#rename");

let projects: Project[] = [];
let selected = localStorage.getItem("selected");
let tab: Tab = "Tasks";
let shown: Tab | null = null;
/** Whether Claude Code reports to Architect in a project's folder, once known. */
const connected = new Map<string, boolean>();

/** "Continue on PC" on the Mac: gets the project with git, and its board from the Mac. */
async function continueHere(m: Moving) {
  try {
    const here = await invoke<{ id: string; name: string; tasks: number } | null>("continue_known", { remote: m.remote });
    let parent: string | null = "";
    let board: Moving["board"] | null = m.board;
    if (here?.tasks) {
      const answer = await message(`This PC has ${here.name} already, with ${count(here.tasks, "task")}. The two boards can't be merged.`, {
        title: "Which board should it have?", buttons: { ok: "Use the Mac's", cancel: "Keep the PC's" },
      });
      if (answer !== "Use the Mac's") board = null;
      else if (!(await confirm("Replace the PC's board?", `Its ${count(here.tasks, "task")} and decisions are deleted. That can't be undone.`, "Replace"))) return;
    } else if (!here) parent = (await open({ directory: true, title: `Where should ${m.name} go?` })) as string | null;
    if (parent === null) return;
    const done = busy("Getting the project", `${m.branch} of ${m.remote}. A large one takes a while.`);
    const id = await invoke<string>("continue_project", { parent, name: m.name, remote: m.remote, branch: m.branch, board }).finally(done);
    await reload();
    select(id, "Tasks");
    tell({ continued: m.id });
    if (!(await invoke<boolean>("is_connected", { id }))) await askConnect(current()!);
  } catch (error) {
    await fail(error);
  }
}

/** On a Mac nothing shows until its sidebar picks a project: showing one takes its terminals from the PC's window. */
let away = remote;

const current = () => projects.find((p) => p.id === selected);

/** The tab a project opens on: the one used last there, or the one the settings name. */
function opening(id: string | null): Tab {
  const always = tabNames[tabIds.indexOf(setting("general.startupTab", "last"))];
  const last = JSON.parse(localStorage.getItem("tabs") ?? "{}")[id ?? ""];
  return always ?? (tabNames.includes(last) || String(last).startsWith("plugin:") ? last : "Tasks");
}

function select(id: string, to: Tab = id === selected ? tab : opening(id)) {
  away = false;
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
  tellMac();
  if (away) {
    leave();
    header.replaceChildren();
    page.hidden = false;
    return page.replaceChildren(element("h2", "No project selected"), element("p", "Pick one in the sidebar, or add a folder of this PC."), button("Add Project Folder…", addFolder, "primary"));
  }
  page.hidden = !!p;
  if (!p) {
    header.replaceChildren();
    leave();
    page.replaceChildren(element("h2", "No projects yet"), element("p", "Add a folder to start."));
    return;
  }
  if (!connected.has(p.id)) checkConnected(p.id);
  heading(p);
  // Not for good: at the start the plugins are not read yet.
  const now = tab.startsWith("plugin:") && !pluginTabs(p).some((x) => x.tab === tab) ? "Overview" : tab;
  if (shown !== now) leave();
  shown = now;
  localStorage.setItem("tabs", JSON.stringify({ ...JSON.parse(localStorage.getItem("tabs") ?? "{}"), [p.id]: tab }));
  hostOf(now).hidden = false;
  viewOf(now).show(p, hostOf(now));
  const active = document.activeElement;
  if (focused && (!active || active === document.body)) document.querySelector<HTMLElement>(`[data-key="${CSS.escape(focused)}"]`)?.focus();
}

/** What the Mac's sidebar shows. */
let told = "";
/** The project its sidebar has selected. */
let there: string | null = null;
function tellMac() {
  if (!remote) return;
  const list = projects.map((p) => ({ id: p.id, name: p.name, path: p.worktree ?? p.path, open: p.tasks.filter(isOpen).length, work: terminals.kindsOf(p.id)[0] ?? null }));
  const now = JSON.stringify(list);
  if (now !== told) tell({ projects: list });
  told = now;
  if (away || selected === there) return;
  there = selected;
  tell({ selected });
}

/** Hides the tab that is shown. */
function leave() {
  if (!shown) return;
  viewOf(shown).hide?.();
  hostOf(shown).hidden = true;
  shown = null;
}

/** Ids of the projects whose terminals are folded away. */
const folded = new Set<string>(JSON.parse(localStorage.getItem("folded") ?? "[]"));

function fold(id: string) {
  if (!folded.delete(id)) folded.add(id);
  localStorage.setItem("folded", JSON.stringify([...folded]));
  render();
}

function sidebar(shown?: Project) {
  find("#projects").replaceChildren(...projects.map((p) => section(p, p === shown)));
  storageRow();
}

/** A project in the sidebar: its row, then its terminals (App/SidebarView.swift). */
function section(p: Project, current: boolean) {
  const sessions = terminals.all(p.id);
  const closed = folded.has(p.id);
  const head = element("div", "", "project-row");
  if (current) head.classList.add("current");
  if (current && tab !== "Sessions") head.classList.add("selected");

  const arrow = button("", () => fold(p.id), "fold");
  arrow.append(icon(closed ? "right" : "down"));
  arrow.disabled = !sessions.length;
  arrow.setAttribute("aria-label", closed ? "Show terminals" : "Hide terminals");
  arrow.dataset.key = `fold-${p.id}`;

  const name = button("", () => select(p.id), "name");
  name.title = p.worktree ?? p.path;
  name.dataset.key = p.id;
  if (current) name.setAttribute("aria-current", "page");
  name.append(element("span", p.name));
  if (closed && sessions.length) name.append(element("small", String(sessions.length)), terminals.projectMark(p.id));
  const n = p.tasks.filter(isOpen).length;
  if (n) name.append(Object.assign(element("span", String(n), "count"), { title: count(n, "open task") }));

  const plus = iconButton("plus", `New terminal in ${p.name}`, () => newTerminal(p));
  plus.dataset.key = `new-${p.id}`;
  head.append(arrow, name, plus);
  head.oncontextmenu = (e) => projectMenu(e, p);

  const item = element("li");
  item.append(head);
  if (closed) return item;
  for (const t of sessions) {
    const kind = terminals.kindOf(t.id);
    const line = button("", () => (terminals.show(t), select(p.id, "Sessions")), "terminal");
    line.append(terminals.tile(t.id), element("span", t.name, "label"), terminals.mark(t.id));
    line.dataset.key = t.id;
    line.title = t.name;
    if (kind === "needsInput") line.classList.add("asking");
    if (current && tab === "Sessions" && terminals.focusedIn(p.id) === t.id) line.setAttribute("aria-current", "true");
    item.append(line);
  }
  return item;
}

function projectMenu(e: MouseEvent, p: Project) {
  const i = projects.indexOf(p);
  popup(e, [
    ["New Terminal", () => newTerminal(p)],
    ["Reveal in File Explorer", () => run("reveal", { path: p.worktree ?? p.path })],
    null,
    ["Rename…", () => askName(p)],
    ...(i > 0 ? ([["Move Up", () => change("move_project", { id: p.id, step: -1 })]] as [string, () => unknown][]) : []),
    ...(i < projects.length - 1 ? ([["Move Down", () => change("move_project", { id: p.id, step: 1 })]] as [string, () => unknown][]) : []),
    connected.get(p.id) === false ? ["Connect Claude Code…", () => askConnect(p)] : ["Disconnect from Claude Code", () => connect(p, false)],
    null,
    ["Remove from Architect…", () => remove(p)],
  ]);
}

/** The free space at the bottom of the sidebar; it opens the storage sheet. */
let drive: { free: number; total: number } | undefined;
function storageRow() {
  const row = find<HTMLButtonElement>("#storage");
  const p = current();
  row.hidden = !drive || !p;
  if (!drive || !p) return;
  const free = drive.free >= 1e12 ? `${(drive.free / 1e12).toFixed(2)} TB` : `${Math.round(drive.free / 1e9)} GB`;
  const top = element("span");
  top.append(icon("drive"), element("span", "Storage"), element("span", `${free} free`));
  const bar = element("span", "", drive.free / drive.total < 0.1 ? "capacity low" : "capacity");
  const used = element("i");
  used.style.width = `${(1 - drive.free / drive.total) * 100}%`;
  bar.append(used);
  row.replaceChildren(top, bar);
  row.onclick = openStorage;
}
async function readSpace() {
  const drives = await invoke<{ free: number; total: number }[]>("storage_space").catch(() => null);
  drive = drives?.[0]?.total ? drives[0] : undefined;
  storageRow();
}

function heading(p: Project) {
  // A menu the owner has open stays: agents and terminals redraw the window at any time.
  if (header.dataset.project === p.id && header.querySelector("details[open]")) return drawTabs(p);
  header.dataset.project = p.id;
  const title = element("div", p.name, "title");
  title.title = p.worktree ?? p.path;
  const tabs = element("div", "", "tabbar");
  header.replaceChildren(title, branchMenu(p), tabs);
  if (document.body.classList.contains("nosidebar") && !remote) {
    const side = iconButton("sidebar", "Show sidebar (Ctrl+B)", toggleSidebar);
    side.dataset.key = "sidebar";
    header.prepend(side);
  }
  drawTabs(p); // last: what is left of the row is its width
}

function drawTabs(p: Project) {
  const own = pluginTabs(p);
  const pick = (name: Tab) => {
    select(p.id, name);
    const found = own.find((x) => x.tab === name);
    if (found) openPanel(found.plugin, found.panel, p);
  };
  const at = tab.startsWith("plugin:") && !own.some((x) => x.tab === tab) ? "Overview" : tab;
  tabBar(header.querySelector<HTMLElement>(".tabbar")!, at, own.map((x) => ({ tab: x.tab, title: x.panel.title })), (name) => viewOf(name).badge?.(p) ?? 0, pick, openSettings);
}

new ResizeObserver(() => {
  const p = current();
  if (p && header.querySelector(".tabbar")) drawTabs(p);
}).observe(header);

// MARK: changes

async function reload() {
  projects = await invoke<Project[]>("projects");
  render();
  projectsChanged(projects);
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
  async runInTerminal(p, name, line, place) {
    select(p.id, "Sessions");
    const t = await terminals.open(p, name, undefined, place);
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

async function addFolder() {
  const path = await open({ directory: true, title: "Add a project folder" });
  if (!path) return;
  const known = projects.length;
  const id = await change<string>("add_project", { path });
  if (!id) return;
  select(id, "Tasks");
  const p = current()!;
  if (projects.length > known && !(await invoke<boolean>("is_connected", { id }))) await askConnect(p);
}

for (const cancel of document.querySelectorAll<HTMLElement>("dialog .cancel")) cancel.onclick = () => cancel.closest("dialog")!.close();

// MARK: commands and keys

/** Changes the project shown by `step` places, around the ends. */
function step(by: number) {
  const i = projects.findIndex((p) => p.id === selected);
  if (i >= 0) select(projects[(i + by + projects.length) % projects.length].id);
}
async function newTerminal(p: Project) {
  select(p.id, "Sessions");
  await terminals.open(p, `Terminal ${terminals.all(p.id).length + 1}`);
  render();
}
const has = () => !!current();
const known = new Set(commands.map((c) => c.id));
addCommands(
  ...[
    { id: "palette.open", title: "Command Palette…", keys: "ctrl+shift+p", run: () => openPalette(found()) },
    { id: "app.settings", title: remote ? "Settings of This PC…" : "Settings…", keys: remote ? undefined : "ctrl+,", run: openSettings },
    { id: "view.toggleSidebar", title: "Toggle Sidebar", keys: "ctrl+b", when: () => !remote, run: toggleSidebar },
    { id: "tasks.new", title: "New Task", keys: "ctrl+shift+n", when: has, run: () => editTask(current()!, null, app) },
    { id: "terminal.new", title: "New Terminal", keys: "ctrl+shift+t", when: has, run: () => newTerminal(current()!) },
    { id: "project.next", title: "Next Project", keys: "ctrl+alt+down", when: has, run: () => step(1) },
    { id: "project.previous", title: "Previous Project", keys: "ctrl+alt+up", when: has, run: () => step(-1) },
    { id: "plugins.reload", title: "Reload Plugins", run: loadPlugins },
    { id: "plugins.export", title: "Export My Setup as a Plugin…", run: exportSetup },
    { id: "project.add", title: "Add Project Folder…", run: addFolder },
    ...tabNames.map((name, i) => ({ id: `tab.${tabIds[i]}`, title: name, keys: i < 9 ? `ctrl+${i + 1}` : undefined, when: has, run: () => select(current()!.id, name) })),
  ].filter((c) => !known.has(c.id)), // a tab's own module knows better
);

/** What the palette finds besides the commands. */
const found = () => [
  ...projects.map((p) => ({ title: p.name, group: "Project", run: () => select(p.id) })),
  ...projects.flatMap((p) =>
    p.tasks.map((t) => ({ title: `${ref(p, t)} ${t.title}`, group: p.name, hidden: true, run: () => (select(p.id, "Tasks"), editTask(p, t, app)) })),
  ),
  ...themes().map((t) => ({ title: `Theme: ${t.name}`, group: "", hidden: true, run: () => selectTheme(t.id) })),
  { title: "Theme: Follow Windows", group: "", hidden: true, run: () => selectTheme("system") },
];

function place(target: Element): Place {
  if (target.closest(".xterm")) return "terminal";
  if (target.closest(".cm-editor")) return "editor";
  if (target.closest("input:not([type=checkbox], [type=radio]), textarea, select, [contenteditable=true]")) return "input";
  return target.closest("button, summary, a, input") ? "button" : "other";
}

// Before the editor and the terminal see the key. A dialog has its own keys, apart from the settings' own shortcut.
addEventListener(
  "keydown",
  (e) => {
    const keys = pressed(e);
    // The shortcut editor's buttons take the press themselves.
    if (!keys || e.defaultPrevented || e.isComposing || (e.target as Element).closest(".settings .keys") || !allowed(keys, place(e.target as Element))) return;
    const command = commandFor(keys, setting<Record<string, string>>("keys", {}));
    const dialog = document.querySelector("dialog[open]");
    if (!command || (dialog && !(command.id === "app.settings" && dialog.classList.contains("settings")))) return;
    e.preventDefault();
    e.stopPropagation();
    if (!e.repeat) runCommand(command);
  },
  true,
);

// MARK: the window

setupSidebar(() => render());
find("#settings").append(icon("gear"));
find("#settings").onclick = openSettings;
find("#hide-sidebar").append(icon("sidebar"));
find("#hide-sidebar").onclick = toggleSidebar;
find("#add").append(icon("plus"));
find("#add").onclick = (e) => popup(e as MouseEvent, [["Add Project Folder…", addFolder], ["Pair Another Computer…", () => openSettings("Remote access")]]);
onSettings(() => projects.length && render());
// settings.json may have been edited by hand.
addEventListener("focus", () => loadSettings().catch(fail));

// Reloading the page would lose unsaved files, and the web view's own menu offers it.
addEventListener("keydown", (e) => {
  if (e.key === "F5" || ((e.ctrlKey || e.metaKey) && ["r", "p"].includes(e.key.toLowerCase()))) e.preventDefault();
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
addCommands({ id: "app.quit", title: "Quit Architect", when: () => !remote, run: () => ((quitting = true), getCurrentWindow().close()) });
addCommands({ id: "app.quitAll", title: "Quit and Stop All Terminals", when: () => !remote, run: () => ((stopping = true), getCurrentWindow().close()) });
/** Set once the owner chose Quit: closing the window alone leaves the app in the tray while Macs are paired. */
let quitting = false;
listen("quit", () => ((quitting = true), getCurrentWindow().close()));
getCurrentWindow().onCloseRequested(async (event) => {
  if (!stopping && !quitting && (await invoke<boolean>("remote_hide").catch(() => false))) return event.preventDefault();
  const connected = (await remoteState().catch(() => null))?.paired.filter((m) => m.connected).map((m) => m.name) ?? [];
  const n = terminals.all().length;
  const unsaved = hasUnsaved();
  const ends = stopping || !setting("general.quitKeepsTerminals", true);
  const lost = [
    connected.length && `${connected.join(" and ")} ${connected.length === 1 ? "is" : "are"} connected and will be cut off.`,
    unsaved.length && `Unsaved changes in ${unsaved.join(", ")} are lost.`,
    n && ends && `${count(n, "terminal")} will be closed, and what runs in ${n === 1 ? "it" : "them"} is stopped.`,
  ].filter(Boolean);
  if (lost.length && !(await confirm("Quit Architect?", lost.join(" "), "Quit"))) {
    stopping = quitting = false;
    return event.preventDefault();
  }
  if (stopping) await run("stop_terminals"); // the setting is followed in main.rs
});

window.architect = {
  select(id, to) {
    there = id;
    if (projects.some((p) => p.id === id)) select(id, ...(to ? [to as Tab] : []));
  },
  hide() {
    away = true;
    render();
  },
  addProject: addFolder,
  unsaved: hasUnsaved,
  run(id) {
    const c = commands.find((c) => c.id === id);
    if (c && (c.when?.() ?? true) && !document.querySelector("dialog[open]")) runCommand(c);
  },
  addTask: (id, title, detail) => change("add_task", { project: id, fields: { title, detail } }),
  continueHere,
  async again(here) {
    if (!here) away = true; // or it would take a terminal from whoever is at the PC
    listenAgain();
    // Updated in the meantime: this page is the old one.
    if ((await invoke("plugin:app|version")) !== version && !hasUnsaved().length) return tell({ reload: true });
    await loadSettings().catch(fail);
    await terminals.again();
    await reload();
  },
};
let version: unknown;

try {
  if (remote) version = await invoke("plugin:app|version");
  await loadSettings().catch(fail); // a damaged settings.json leaves the defaults
  projects = await invoke<Project[]>("projects");
  tab = opening(selected ?? projects[0]?.id ?? null);
  render();
  onPlugins(render);
  setupPlugins().catch(fail);
  projectsChanged(projects);
  checkForUpdates().catch(console.warn); // offline is fine
  readSpace();
  setInterval(readSpace, 600_000);
  terminals.onChange(() => isDragging() || render());
  await terminals.restore(projects).catch(fail);
  render();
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
  find<HTMLButtonElement>("#add").disabled = true;
  page.replaceChildren(element("h2", "Architect can't start"), element("p", String(error)));
}
