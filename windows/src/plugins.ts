/** What plugins add to the window (docs/PLUGINS.md). Rust reads them and says what is on and allowed. */
import { Channel, invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { type Tab, type View, app } from "./app";
import { type Command, addCommands, commands } from "./commands";
import type { Project } from "./model";
import { color, slots } from "./palettes.ts";
import { type Palette } from "./palettes.ts";
import { type PluginLanguage, type Snippets, plugEditor } from "./plugins-editor";
import { type Setting, check, settingsList } from "./settings-list.ts";
import { plugSettings } from "./settings";
import { current, onTheme, plugThemes } from "./theme";
import { button, element, fail, run } from "./ui";
import "./plugins.css";

export interface Panel {
  id: string;
  where: "tab" | "overview" | "terminal";
  title: string;
}
export interface Plugin {
  id: string;
  name: string;
  title: string;
  version: string;
  description: string;
  author: string;
  homepage: string;
  permissions: string[];
  /** The project it is in; null for the owner's own. */
  project: string | null;
  linked: boolean;
  git: boolean;
  /** Its plugin.json can be used. */
  ok: boolean;
  counts: string;
  problems: string[];
  themes: Palette[];
  commands: { id: string; title: string; run: string; where: "terminal" | "split" | "background"; keys: string | null }[];
  languages: PluginLanguage[];
  snippets: Snippets;
  defaults: Record<string, unknown>;
  declared: Setting[];
  keys: Record<string, string>;
  panels: Panel[];
  on: boolean;
  /** On, and the first of its name. */
  active: boolean;
  trusted: boolean;
  granted: string[];
  /** The ids of the commands that may run. */
  allowed: string[];
}

let all: Plugin[] = [];
/** What came up when a plugin was put to use, by its id. */
let notes: Record<string, string[]> = {};
let mine: Command[] = [];
const listeners: (() => void)[] = [];
export const plugins = () => all;
export const notesOf = (p: Plugin) => [...p.problems, ...(notes[p.id] ?? [])];
/** Runs `f` after the plugins were read again. */
export const onPlugins = (f: () => void) => void listeners.push(f);

/** Reads all plugins again and puts to use what the ones that are on add. */
export async function loadPlugins() {
  const found = await run<Plugin[]>("plugins");
  if (!found) return;
  all = found;
  const active = all.filter((p) => p.active);
  notes = plugEditor(active);
  const note = (p: Plugin, text: string) => (notes[p.id] ??= []).push(text);
  for (const p of all) if (p.on && !p.active) note(p, `Another plugin named ${p.name} is on, so this one is left out.`);

  const declared = active.flatMap((p) => p.declared);
  const known = new Map([...settingsList, ...declared].map((s) => [s.key, s]));
  const defaults: Record<string, unknown> = {};
  for (const p of active) {
    for (const [key, value] of Object.entries(p.defaults)) {
      const s = known.get(key), wrong = s && check(s, value);
      if (!s) note(p, `settings.json: there is no setting ${key} in the Windows app.`);
      else if (wrong) note(p, `settings.json: ${key} ${wrong}.`);
      else if (!Object.hasOwn(defaults, key)) defaults[key] = value;
    }
  }
  const keys: Record<string, string> = Object.assign({}, ...active.map((p) => p.keys).reverse());

  for (const c of mine) if (commands.includes(c)) commands.splice(commands.indexOf(c), 1);
  mine = [];
  for (const p of active) {
    const own: Command[] = p.commands.filter((c) => p.allowed.includes(c.id)).map((c) => ({
      id: `${p.name}.${c.id}`, title: c.title, keys: c.keys ?? undefined, when: () => !!projectFor(p), run: () => start(p, c),
    }));
    for (const panel of p.panels) own.push({ id: `${p.name}.panel.${panel.id}`, title: `Open Panel: ${panel.title}`, when: () => !!projectFor(p), run: () => openPanel(p, panel) });
    for (const c of own) {
      // It may not take the place of a command that is there: a plugin "file" with a command "save" would become Save.
      if (commands.some((x) => x.id === c.id)) note(p, `${c.id} is taken by another command, so this one is left out.`);
      else (addCommands(c), mine.push(c));
    }
  }
  plugThemes(active.flatMap((p) => p.themes));
  plugSettings({ defaults, declared, keys });
  for (const f of listeners) f();
}

/** Where a plugin works: a project's in its own project, the owner's in the one that is shown. */
function projectFor(p: Plugin): Project | undefined {
  return p.project ? app.projects().find((x) => x.id === p.project) : app.current();
}

function start(p: Plugin, c: Plugin["commands"][number]) {
  const project = projectFor(p);
  if (!project) return;
  if (c.where === "background") return background(project, p, c);
  return app.runInTerminal(project, c.title, c.run, c.where === "split" ? "right" : undefined);
}

// MARK: dialogs

export function dialog(title: string) {
  const d = element("dialog", "", "plugins-dialog");
  d.setAttribute("aria-label", title);
  const body = element("div", "", "plugins-scroll"), foot = element("div", "", "plugins-foot");
  d.append(element("h2", title), body, foot);
  d.addEventListener("close", () => d.remove());
  document.body.append(d);
  d.showModal();
  return { d, body, foot };
}

/** A command run in the background, and what it prints. Closing the dialog stops it. */
async function background(project: Project, p: Plugin, c: Plugin["commands"][number]) {
  const { d, body, foot } = dialog(c.title);
  const text = element("pre", "Running…", "plugins-output");
  text.tabIndex = 0;
  const status = element("span", "", "plugins-note");
  status.setAttribute("role", "status");
  const id = crypto.randomUUID();
  const halt = () => run("plugin_stop", { run: id });
  const stop = button("Stop", halt);
  body.append(element("code", c.run), text);
  foot.append(status, stop, button("Close", () => d.close(), "primary"));
  let said = "", over = false;
  const output = new Channel<{ text?: string; code?: number }>((m) => {
    if (m.text !== undefined) {
      said += m.text;
      if (said.length > 200_000) said = said.slice(-150_000);
      const end = text.scrollHeight - text.scrollTop - text.clientHeight < 40;
      text.textContent = said;
      if (end) text.scrollTop = text.scrollHeight;
    } else {
      over = true;
      stop.remove();
      if (!said) text.textContent = "(no output)";
      status.textContent = m.code === 0 ? "Done" : `Ended with status ${m.code}`;
    }
  });
  d.addEventListener("close", () => over || halt());
  try {
    await invoke("plugin_run", { project: project.id, id: p.id, command: c.id, run: id, output });
  } catch (e) {
    d.close();
    await fail(e);
  }
}

/** The question for a line a panel wants to run: the exact line, and whether to remember it. */
function ask({ id, title, line }: { id: string; title: string; line: string }) {
  const { d, body, foot } = dialog(`${title} wants to run this line in a new terminal`);
  const label = element("label", "", "check"), always = element("input");
  always.type = "checkbox";
  label.append(always, "Always run this exact line without asking");
  body.append(element("code", line, "plugins-line"), element("p", "It runs as you, with your files and your network.", "plugins-note"), label);
  let answer = "no";
  const no = button("Don't run", () => d.close());
  foot.append(no, button("Run", () => ((answer = always.checked ? "always" : "once"), d.close())));
  no.focus(); // the owner may be typing: Enter or Space must not run it
  d.addEventListener("close", () => run("plugin_answer", { id, answer }));
}

// MARK: panels

/** The panels at a place that a project shows. */
export const panelsOf = (p: Project, where: Panel["where"]) =>
  all.filter((x) => x.active && (!x.project || x.project === p.id)).flatMap((plugin) => plugin.panels.filter((x) => x.where === where).map((panel) => ({ plugin, panel })));

export const panelTab = (plugin: Plugin, panel: Panel): Tab => `plugin:${plugin.name}/${panel.id}`;
export const pluginTabs = (p: Project) => panelsOf(p, "tab").map((x) => ({ ...x, tab: panelTab(x.plugin, x.panel) }));

/** Shows a panel in a window of its own: its page is not trusted with being in this one. */
export async function openPanel(plugin: Plugin, panel: Panel, project = projectFor(plugin)) {
  if (project) await run("plugin_panel", { project: project.id, id: plugin.id, panel: panel.id });
}

let drawn = "";
/** What a plugin's tab holds here: the way to its window. */
export const panelView = (tab: Tab): View => ({
  show(p, host) {
    const found = pluginTabs(p).find((x) => x.tab === tab);
    const now = JSON.stringify([p.id, tab, found?.plugin.granted, found?.panel.title]);
    if (now === drawn && host.childElementCount) return;
    drawn = now;
    if (!found) return host.replaceChildren();
    const { plugin, panel } = found;
    const box = element("div", "", "plugins-panel");
    const open = button("Open panel", () => openPanel(plugin, panel, p), "primary");
    open.dataset.key = "panel-open";
    box.append(
      element("h3", panel.title),
      element("p", `A panel of ${plugin.title}. It opens in a window of its own, apart from the rest of Architect.`, "plugins-note"),
      element("p", plugin.granted.length ? `You allowed it: ${plugin.granted.join(", ")}.` : "You allowed it nothing yet. Settings › Plugins changes that.", "plugins-note"),
      open,
    );
    host.replaceChildren(box);
  },
});

let folders = "";
/** After each change of the projects: open panels hear of tasks, and a new project's plugins are read. */
export function projectsChanged(projects: Project[]) {
  const now = JSON.stringify(projects.map((p) => [p.id, p.path]));
  if (now !== folders) {
    folders = now;
    void loadPlugins();
  }
  if (all.some((p) => p.active && p.panels.length)) invoke("plugin_projects_changed").catch(console.warn);
}

export async function setupPlugins() {
  const tell = () => {
    const p = current();
    invoke("plugin_theme", { dark: p.dark, colors: Object.fromEntries(slots.map((s) => [s, color(p, s)])) }).catch(console.warn);
  };
  onTheme(tell);
  tell();
  const projectOf = (id: string) => app.projects().find((p) => p.id === id);
  await listen<{ id: string; title: string; line: string }>("plugin-ask", (e) => ask(e.payload));
  await listen<{ project: string; title: string; line: string }>("plugin-run", (e) => {
    const p = projectOf(e.payload.project);
    if (p) void app.runInTerminal(p, e.payload.title, e.payload.line);
  });
  await listen<{ project: string; path: string; line: number | null }>("plugin-open", (e) => {
    const p = projectOf(e.payload.project);
    if (p) app.openFile(p, e.payload.path, e.payload.line ?? undefined);
  });
}
