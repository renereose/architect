/** Settings › Plugins, and the review of what a plugin adds and asks for before it is on. */
import { invoke } from "@tauri-apps/api/core";
import { open, save } from "@tauri-apps/plugin-dialog";
import { app } from "./app";
import { keysOf, parseShortcut, shown } from "./commands";
import { type Plugin, dialog, loadPlugins, notesOf, plugins } from "./plugins";
import { settingsList } from "./settings-list.ts";
import { button, confirm, count, element, fail, run } from "./ui";

const known = ["tasks:read", "tasks:write", "files:read", "terminal:run", "network"];
type Kind = "install" | "link" | "update" | "trust" | "allow" | "permissions";
interface Review {
  key: string;
  kind: Kind;
  plugin: Plugin;
  existing: Plugin | null;
}

// MARK: the review

const meaning = (p: Plugin, permission: string) =>
  ({
    "terminal:run": p.commands.length ? "runs the shell lines listed below" : "its panels may ask to run a line in a new terminal; you are asked each time",
    "tasks:read": "reads this project's tasks, and hears when one changes",
    "tasks:write": "adds tasks and changes their status, under its own name",
    "files:read": "opens the project's files in the Code tab, and hears when one is saved",
    network: "lets its panels reach the internet",
  })[permission] ?? "unknown to this version; never granted";
const places = { tab: "Tab", overview: "Overview card", terminal: "Terminal panel" };
const where = { terminal: "in a new terminal", split: "in a new terminal to the right", background: "in the background, its output in a window" };

function box(text: string, on: boolean) {
  const label = element("label", "", "check"), input = element("input");
  input.type = "checkbox";
  input.checked = on;
  label.append(input, text);
  return { label, input };
}

/** Shows everything a plugin adds and asks for. Only what is ticked is granted, and only the lines shown are allowed. */
function review(r: Review) {
  const { kind, plugin: p, existing } = r;
  const update = kind === "update";
  const headings: Record<Kind, string> = {
    install: `Install ${p.title}?`, link: `Add ${p.title} from a folder?`, update: `Update ${p.title}?`, trust: `Trust ${p.title} for this project?`,
    allow: `Allow ${p.title} to run commands?`, permissions: `Permissions of ${p.title}`,
  };
  const { d, body, foot } = dialog(headings[kind]);
  const note = (text: string) => element("p", text, "plugins-note");
  const version = update ? `Version ${existing?.version || "?"} → ${p.version || "?"}` : p.version ? `Version ${p.version}` : "No version";
  body.append(note([version, p.author && `by ${p.author}`, p.name].filter(Boolean).join(" · ")));
  if (p.description) body.append(element("p", p.description));
  if (p.homepage) body.append(note(p.homepage));
  if (kind === "trust") body.append(note("Trusting lets this plugin from the project add its themes, languages, snippets, settings and shortcuts. Its commands run only if you also allow them below."));
  body.append(element("h3", "Adds"), element("p", p.counts), element("h3", "Asks for"));

  const ticks = new Map<string, HTMLInputElement>();
  // What it had, as far as it still asks for it. A new permission is never ticked.
  const allow = box("Allow it to run these commands, exactly as shown", kind === "allow" || p.granted.includes("terminal:run"));
  if (!p.permissions.length) body.append(element("p", "Nothing"));
  for (const permission of new Set(p.permissions)) {
    const isNew = update && !existing?.permissions.includes(permission);
    const text = `${permission}: ${meaning(p, permission)}`;
    let row: HTMLElement = element("p", text);
    if (known.includes(permission) && !(permission === "terminal:run" && p.commands.length)) {
      const made = box(text, p.granted.includes(permission));
      ticks.set(permission, made.input);
      row = made.label;
    }
    if (isNew) row.append(element("strong", " New", "plugins-new"));
    body.append(row);
  }
  for (const gone of update ? (existing?.permissions ?? []).filter((x) => !p.permissions.includes(x)) : []) body.append(note(`No longer asks for ${gone}`));
  if (ticks.size) body.append(note("Only what you tick is granted. You can change it later in Settings › Plugins."));

  if (p.panels.length) {
    body.append(element("h3", "Panels"), ...p.panels.map((x) => element("p", `${places[x.where]} · ${x.title}`)));
    body.append(note("Web pages from the plugin's folder, each in a window of its own: no network unless granted above, no other files."));
  }
  const asksToRun = p.permissions.includes("terminal:run");
  if (p.commands.length) {
    body.append(element("h3", "Commands"));
    for (const c of p.commands) {
      const keys = c.keys && parseShortcut(c.keys);
      body.append(element("p", `${c.title} · ${where[c.where]}${keys ? ` · ${shown(keys)}` : ""}`), element("code", c.run, "plugins-line"));
    }
    if (asksToRun) body.append(allow.label, note("They run as you, with your files and your network, when you pick one. In a terminal of this app the shell is PowerShell. A command whose line changes later asks again."));
    else body.append(note("It does not ask for terminal:run, so these commands stay off."));
  }
  const keys = Object.entries(p.keys);
  if (keys.length) {
    body.append(element("h3", "Shortcuts it sets (yours in Settings win)"));
    for (const [id, k] of keys) {
      const text = keysOf({ id, title: id, run() {} }, { [id]: k });
      body.append(element("p", `${id}  ${text ? shown(text) : "no shortcut"}`));
    }
  }
  const defaults = Object.entries(p.defaults);
  if (defaults.length) body.append(element("h3", "Settings it changes (yours win)"), ...defaults.map(([k, v]) => element("p", `${k}: ${JSON.stringify(v)}`)));
  if (p.problems.length) body.append(element("h3", "Left out"), ...p.problems.map((x) => element("p", x, "plugins-problem")));

  const problem = element("p", "", "plugins-problem bad");
  problem.setAttribute("role", "alert");
  const titles: Record<Kind, string> = { install: "Install", link: "Add", update: "Update", trust: "Trust", allow: "Save", permissions: "Save" };
  let done = false;
  const go = button(titles[kind], async () => {
    go.disabled = true;
    try {
      const grant = [...ticks].filter(([, input]) => input.checked).map(([name]) => name);
      const commandsOn = asksToRun && (p.commands.length ? allow.input.checked : !!ticks.get("terminal:run")?.checked);
      await invoke("plugin_confirm", { key: r.key, allow: commandsOn, replace: replace.input.checked, grant });
      done = true;
      d.close();
    } catch (e) {
      problem.textContent = String(e);
      go.disabled = false;
    }
    await loadPlugins(); // also after a failure: the old one may be gone already
  }, "primary");
  const replace = box(`Replace the installed ${p.name}`, false);
  if (existing && !update) {
    go.disabled = true;
    replace.input.onchange = () => (go.disabled = !replace.input.checked);
    foot.append(replace.label, element("span", "", "space"));
  }
  const cancel = button("Cancel", () => d.close());
  foot.append(problem, cancel, go);
  cancel.focus();
  d.addEventListener("close", () => done || run("plugin_cancel", { key: r.key }));
}

/** Runs what gives a review, and shows it. */
async function prepare(command: string, args: Record<string, unknown>) {
  const r = await run<Review | null>(command, args);
  if (r) review(r);
  return r;
}

// MARK: getting one

function askAddress() {
  const { d, body, foot } = dialog("Install from a Git address");
  const input = element("input"), problem = element("p", "", "plugins-problem bad");
  input.placeholder = "https://github.com/owner/plugin.git";
  input.spellcheck = false;
  input.setAttribute("aria-label", "Git address");
  problem.setAttribute("role", "alert");
  body.append(element("p", "Architect downloads it and shows what it adds and asks for. Nothing is installed until you agree.", "plugins-note"), input, problem);
  const go = button("Continue", async () => {
    [go.disabled, go.textContent, problem.textContent] = [true, "Downloading…", ""];
    try {
      const r = await invoke<Review>("plugin_download", { url: input.value, path: null });
      if (!d.isConnected) return void run("plugin_cancel", { key: r.key }); // closed meanwhile
      d.close();
      review(r);
    } catch (e) {
      problem.textContent = String(e);
    }
    [go.disabled, go.textContent] = [false, "Continue"];
  }, "primary");
  input.onkeydown = (e) => e.key === "Enter" && !go.disabled && go.click();
  foot.append(button("Cancel", () => d.close()), go);
  input.focus();
}

interface Entry {
  name: string;
  repository: string;
  path: string | null;
  description: string;
  tag: string;
}

/** The public list, loaded when this opens and not before. By GitHub's own interface, which the window may already reach. */
async function browse() {
  const { d, body, foot } = dialog("Browse plugins");
  foot.append(button("Close", () => d.close()));
  body.append(element("p", "The public list in Architect's repository. Anyone can propose an entry, so look at each plugin in the review before installing it.", "plugins-note"));
  const state = element("p", "Loading…");
  state.setAttribute("role", "status");
  body.append(state);
  try {
    const answer = await fetch("https://api.github.com/repos/renereose/architect/contents/plugins/index.json", {
      headers: { Accept: "application/vnd.github.raw+json" }, credentials: "omit", referrerPolicy: "no-referrer", cache: "no-store", signal: AbortSignal.timeout(20_000),
    });
    if (!answer.ok) throw new Error(`The list could not be loaded (status ${answer.status}).`);
    if (Number(answer.headers.get("Content-Length")) > 512_000) throw new Error("The list is larger than 512 KB.");
    const list = await invoke<{ entries: Entry[]; skipped: number }>("plugin_index", { text: await answer.text() });
    state.textContent = list.skipped ? `${count(list.skipped, "entry").replace("entrys", "entries")} left out: a field was missing or not usable.` : "";
    const rows = element("div", "", "plugins-list");
    for (const e of list.entries) {
      const row = element("div", "", "plugins-item"), head = element("div", "", "plugins-head");
      head.append(element("strong", e.name), element("small", e.tag));
      const there = plugins().some((p) => !p.project && p.name === e.name);
      const install = button(there ? "Installed" : "Install…", async () => {
        [install.disabled, install.textContent, state.textContent] = [true, "Downloading…", ""];
        try {
          const r = await invoke<Review>("plugin_download", { url: e.repository, path: e.path });
          if (!d.isConnected) return void run("plugin_cancel", { key: r.key });
          d.close();
          review(r);
        } catch (error) {
          state.textContent = `${e.name}: ${error}`;
          [install.disabled, install.textContent] = [false, "Install…"];
        }
      });
      install.disabled = there;
      const actions = element("div", "", "row");
      actions.append(install);
      row.append(head, element("p", e.description), element("small", [e.repository, e.path].filter(Boolean).join(" · ")), actions);
      rows.append(row);
    }
    body.append(rows);
  } catch (e) {
    state.textContent = e instanceof Error ? e.message : String(e);
  }
}

export async function exportSetup() {
  const path = await save({ title: "Export my setup as a plugin", defaultPath: "my-setup" });
  if (!path) return;
  if ((await run("plugin_export", { path, known: settingsList.map((s) => s.key) })) !== undefined) await run("reveal", { path });
}

// MARK: the section

const upToDate = new Set<string>();

function item(p: Plugin) {
  const box = element("div", "", "plugins-item"), head = element("div", "", "plugins-head"), actions = element("div", "", "row");
  const source = p.project ? "In the project" : p.linked ? "Linked folder" : p.git ? "From Git" : "Folder";
  head.append(element("strong", p.title), ...[p.version, source].filter(Boolean).map((t) => element("small", t)));
  box.append(head);
  if (p.description) box.append(element("p", p.description));
  if (p.ok) box.append(element("small", p.counts + (p.allowed.length ? " · commands allowed" : "")));
  const asked = p.permissions.filter((x) => known.includes(x)), missing = asked.filter((x) => !p.granted.includes(x));
  if (missing.length) box.append(element("small", `Not granted: ${missing.join(", ")}`));
  for (const text of notesOf(p)) box.append(element("p", text, `plugins-problem${p.ok ? "" : " bad"}`));

  const action = (label: string, f: (b: HTMLButtonElement) => unknown, className = "") => {
    const b: HTMLButtonElement = button(label, () => f(b), className);
    b.dataset.key = `${label}-${p.id}`;
    b.setAttribute("aria-label", `${label} ${p.title}`);
    actions.append(b);
  };
  const usable = p.ok && (!p.project || p.trusted);
  const look = (kind: Kind) => prepare("plugin_review", { id: p.id, kind });
  const change = async (command: string, args: Record<string, unknown> = {}) => (await run(command, { id: p.id, ...args }), await loadPlugins());
  if (p.ok && !usable) action("Trust…", () => look("trust"), "primary");
  if (usable) action(p.on ? "Turn off" : "Turn on", () => change("plugin_set_on", { on: !p.on }));
  const waiting = p.permissions.includes("terminal:run") ? p.commands.length - p.allowed.length : 0;
  if (waiting && p.on) action(`Allow ${count(waiting, "command")}…`, () => look("allow"));
  if (p.allowed.length) action("Disallow commands", () => change("plugin_disallow"));
  if (asked.length && usable) action("Permissions…", () => look("permissions"));
  if (p.git) action(upToDate.has(p.id) ? "Up to date" : "Update", async (b) => {
    [b.disabled, b.textContent] = [true, "Checking…"];
    const r = await prepare("plugin_update", { id: p.id });
    if (r === null) upToDate.add(p.id);
    [b.disabled, b.textContent] = [false, r === null ? "Up to date" : "Update"];
  });
  if (!p.project) action("Remove…", async () => {
    const text = p.linked ? "It is only taken off the list; your folder stays as it is." : "Its folder goes to the Recycle Bin.";
    if (await confirm(`Remove ${p.title}?`, text, "Remove")) await change("plugin_remove");
  });
  action("Show folder", () => run("reveal", { path: p.id }));
  box.append(actions);
  return box;
}

export function pluginsSection(host: HTMLElement) {
  host.append(element("p", "Plugins add themes, languages, snippets, settings, shortcuts, commands and panels, as plain files. File icons are for the Mac app.", "fact"));
  const actions = element("div", "", "row");
  const action = (label: string, f: () => unknown, className = "") => {
    const b = button(label, f, className);
    b.dataset.key = label;
    actions.append(b);
  };
  action("Install from Git address…", askAddress, "primary");
  action("Browse…", browse);
  action("Add local folder…", async () => {
    const folder = await open({ directory: true, title: "Choose a folder with a plugin.json" });
    if (folder) await prepare("plugin_link", { folder });
  });
  action("Reload", loadPlugins);
  action("Export my setup…", exportSetup);
  action("Show plugins folder", async () => {
    try {
      await invoke("reveal", { path: await invoke<string>("plugins_folder") });
    } catch (e) {
      await fail(e);
    }
  });
  host.append(actions);
  const list = (title: string, found: Plugin[], about = "") => {
    host.append(element("h3", title));
    if (about) host.append(element("p", about, "fact"));
    const rows = element("div", "", "plugins-list");
    rows.append(...found.map(item));
    if (found.length) host.append(rows);
  };
  const own = plugins().filter((p) => !p.project);
  list("Yours", own, own.length ? "" : "None yet. Install one from a Git address, or add a folder with a plugin.json.");
  for (const project of app.projects()) {
    const found = plugins().filter((p) => p.project === project.id);
    if (found.length) list(project.name, found, "In this project's .architect\\plugins. Off until you trust them; trust is kept on this computer, not in the project.");
  }
}
