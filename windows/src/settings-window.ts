import { invoke } from "@tauri-apps/api/core";
import { save } from "@tauri-apps/plugin-dialog";
import { tabNames } from "./app";
import { type Command, allowed, commands, keysOf, parseShortcut, pressed, shown } from "./commands";
import { type Palette, color, readTheme, slots } from "./palettes.ts";
import { ordered } from "./pure";
import { onPlugins, plugins } from "./plugins";
import { pluginsSection } from "./plugins-settings";
import { remote } from "./remote";
import { remoteSection } from "./remote-settings";
import { type Setting, check, settingsList } from "./settings-list.ts";
import { onSettings, pluginSettings, setSetting, setting, stored } from "./settings";
import { chosen, current, custom, select, themes } from "./theme";
import { button, confirm, element, fail, run } from "./ui";
import { type IconName, icon } from "./icons";
import "./settings-window.css";

/** The sections, and the start of their settings' keys. */
const sections: [string, string][] = [
  ["General", "general."], ["Appearance", "appearance."], ["Terminal", "terminal."], ["Editor", "editor."], ["Keyboard", "keys"],
  ["Notifications", "notifications."], ["Browser", "browser."], ["Storage", "storage."], ...(remote ? [] : [["Remote access", " "]] as [string, string][]), ["Plugins", " "], ["Advanced", " "],
];
/** Edited by the tab list and the shortcut editor, not by rows of their own. */
const special = ["general.tabOrder", "general.hiddenTabs", "keys"];

const dialog = element("dialog", "", "settings");
dialog.setAttribute("aria-label", "Settings");
const side = element("div", "", "side");
const search = element("input");
search.type = "search";
search.placeholder = "Search settings";
search.setAttribute("aria-label", "Search settings");
const content = element("div", "", "content");
side.append(search);
const icons: Record<string, IconName> = {
  General: "gear", Appearance: "palette", Terminal: "terminal", Editor: "code", Keyboard: "keyboard", Notifications: "bell",
  Browser: "globe", Storage: "drive", "Remote access": "computer", Plugins: "plug", Advanced: "sliders",
};
for (const [name] of sections) {
  const b = button("", () => ((section = name), (search.value = ""), draw()));
  b.append(icon(icons[name]), name);
  b.dataset.section = name;
  side.append(b);
}
side.append(element("span", "", "space"), button("Done", () => dialog.close(), "primary"));
dialog.append(side, content);
document.body.append(dialog);

let section = "General";
/** Brings what is drawn up to the values, without taking what is being typed. */
let updates: (() => void)[] = [];

export function openSettings(at?: unknown) {
  if (typeof at === "string") section = at;
  else if (dialog.open) return dialog.close();
  if (document.querySelector("dialog[open]")) return;
  if (!dialog.open) dialog.showModal();
  draw();
}

function draw() {
  updates = [];
  content.replaceChildren();
  const query = search.value.trim().toLowerCase();
  for (const b of side.querySelectorAll<HTMLElement>("[data-section]")) {
    if (!query && b.dataset.section === section) b.setAttribute("aria-current", "true");
    else b.removeAttribute("aria-current");
  }
  if (query) {
    for (const [name, prefix] of sections) {
      const found = settingsList.filter((s) => s.key.startsWith(prefix) && !special.includes(s.key) && `${s.title} ${s.help} ${s.key}`.toLowerCase().includes(query));
      if (found.length) content.append(element("h3", name), group(found));
    }
    const found = pluginSettings().filter((s) => `${s.title} ${s.help} ${s.key}`.toLowerCase().includes(query));
    if (found.length) content.append(element("h3", "Plugins"), group(found));
    if (!content.childElementCount) content.append(element("p", "No setting matches.", "fact"));
    return;
  }
  const head = element("h2");
  head.append(icon(icons[section]), section);
  content.append(head);
  if (section === "Appearance") content.append(part(themeGallery));
  const prefix = sections.find(([n]) => n === section)![1];
  const own = settingsList.filter((s) => s.key.startsWith(prefix) && !special.includes(s.key));
  if (own.length) content.append(group(own));
  if (section === "General") content.append(part(tabList));
  if (section === "Keyboard") content.append(part(shortcuts));
  if (section === "Plugins") {
    content.append(part(pluginsSection));
    for (const p of plugins().filter((p) => p.active && p.declared.length)) content.append(element("h3", p.title), group(p.declared));
  }
  if (section === "Remote access") content.append(part(remoteSection));
  if (section === "Advanced") content.append(part(advanced));
}

onPlugins(() => {
  if (!dialog.open || search.value) return;
  const at = (document.activeElement as HTMLElement | null)?.dataset.key, top = content.scrollTop;
  draw();
  content.scrollTop = top;
  if (at) content.querySelector<HTMLElement>(`[data-key="${CSS.escape(at)}"]`)?.focus();
});

/** Rows in one card with a line between them. */
function group(of: Setting[]) {
  const box = element("div", "", "group");
  box.append(...of.map(row));
  return box;
}

/** A block that is drawn again after a change, keeping the focus by data-key. */
function part(fill: (host: HTMLElement) => void) {
  const host = element("div", "", "part");
  const again = () => {
    const at = host.contains(document.activeElement) ? (document.activeElement as HTMLElement).dataset.key : undefined;
    host.replaceChildren();
    fill(host);
    if (at) host.querySelector<HTMLElement>(`[data-key="${CSS.escape(at)}"]`)?.focus();
  };
  again();
  updates.push(again);
  return host;
}

onSettings(() => {
  if (dialog.open) for (const update of updates) update();
});

// MARK: one setting

function row(s: Setting) {
  const box = element("div", "", "setting");
  const text = element("div");
  const title = element("strong", s.title);
  const problem = element("small", "", "problem");
  text.append(title, element("small", s.help), problem);
  const reset = button("Reset", () => setSetting(s.key, null));
  reset.setAttribute("aria-label", `Reset ${s.title}`);
  const [control, read, write] = editor(s);
  control.setAttribute("aria-label", s.title);
  control.onchange = () => {
    const value = read(), wrong = check(s, value);
    if (wrong) {
      problem.textContent = `${s.title} ${wrong}.`;
      write(setting(s.key, s.fallback));
    } else {
      problem.textContent = "";
      setSetting(s.key, value);
    }
  };
  const update = () => {
    if (document.activeElement !== control) write(setting(s.key, s.fallback));
    const value = stored(s.key);
    reset.hidden = value === undefined;
    title.classList.toggle("changed", value !== undefined);
    const wrong = value === undefined ? null : check(s, value);
    if (wrong) problem.textContent = `In settings.json: ${wrong}. The default is used.`;
  };
  update();
  updates.push(update);
  box.append(text, reset, control);
  return box;
}

type Control = HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement;
/** The control of a setting's kind, how to read it, and how to show a value in it. */
function editor(s: Setting): [Control, () => unknown, (v: any) => void] {
  if (s.kind === "choice") {
    const c = element("select");
    s.options!.forEach((o, i) => c.append(new Option(s.titles![i], o)));
    return [c, () => c.value, (v) => (c.value = v)];
  }
  if (s.kind === "list" || s.kind === "map") {
    const c = element("textarea");
    c.rows = 3;
    c.spellcheck = false;
    c.placeholder = s.kind === "list" ? "One per line" : "NAME=value, one per line";
    const lines = () => c.value.split("\n").map((l) => l.trim()).filter(Boolean);
    if (s.kind === "list") return [c, lines, (v: string[]) => (c.value = v.join("\n"))];
    // A line without "=" makes the value not a map of text, so it is refused and not lost silently.
    const read = () => (lines().every((l) => l.indexOf("=") > 0) ? Object.fromEntries(lines().map((l) => [l.slice(0, l.indexOf("=")), l.slice(l.indexOf("=") + 1)])) : null);
    return [c, read, (v: Record<string, string>) => (c.value = Object.entries(v).map(([k, x]) => `${k}=${x}`).join("\n"))];
  }
  const c = element("input");
  if (s.kind === "bool") {
    c.type = "checkbox";
    return [c, () => c.checked, (v) => (c.checked = v)];
  }
  if (s.kind === "string") {
    c.spellcheck = false;
    return [c, () => c.value.trim(), (v) => (c.value = v)];
  }
  c.type = "number";
  [c.min, c.max] = s.range!.map(String);
  c.step = s.kind === "int" ? "1" : "0.1";
  if (s.kind === "double") c.step = "any";
  return [c, () => (c.value === "" ? NaN : Number(c.value)), (v) => (c.value = String(v))];
}

// MARK: tabs

function tabList(host: HTMLElement) {
  const all = ordered(tabNames, setting<string[]>("general.tabOrder", []));
  const hidden = setting<string[]>("general.hiddenTabs", []);
  host.append(element("h3", "Tabs"), element("p", "Their order in the bar, and which are in it. Hidden tabs stay in the More menu and keep their shortcuts.", "fact"));
  const lines = element("div", "", "group");
  host.append(lines);
  all.forEach((name, i) => {
    const line = element("div", "", "line");
    const label = element("label", "", "check");
    const shownBox = element("input");
    shownBox.type = "checkbox";
    shownBox.checked = !hidden.includes(name);
    shownBox.dataset.key = `shown-${name}`;
    shownBox.onchange = () => setSetting("general.hiddenTabs", shownBox.checked ? hidden.filter((t) => t !== name) : [...hidden, name]);
    label.append(shownBox, name);
    const move = (step: number, arrow: string, word: string) => {
      const b = button(arrow, () => {
        const next: string[] = [...all];
        [next[i], next[i + step]] = [next[i + step], next[i]];
        setSetting("general.tabOrder", next);
      });
      b.setAttribute("aria-label", `Move ${name} ${word}`);
      b.dataset.key = `${word}-${name}`;
      b.disabled = !all[i + step];
      return b;
    };
    line.append(label, element("span", "", "space"), move(-1, "↑", "up"), move(1, "↓", "down"));
    lines.append(line);
  });
  const reset = button("Reset tabs", async () => (await setSetting("general.tabOrder", null), await setSetting("general.hiddenTabs", null)));
  reset.dataset.key = "reset-tabs";
  host.append(reset);
}

// MARK: shortcuts

/** What Windows, text fields and the web view keep. */
const reserved = ["ctrl+a", "ctrl+c", "ctrl+v", "ctrl+x", "ctrl+z", "ctrl+y", "ctrl+r", "f5", "alt+f4", "alt+tab"];
let recording = "";
let note = "";

function shortcuts(host: HTMLElement) {
  const own = setting<Record<string, string>>("keys", {}), mine = ownKeys();
  host.append(element("p", "Press a shortcut's button, then the new keys. Delete removes the shortcut, Escape cancels.", "fact"));
  const said = element("p", note, "problem");
  said.setAttribute("role", "status");
  host.append(said);
  const lines = element("div", "", "group");
  host.append(lines);
  for (const c of commands) {
    const line = element("div", "", "line");
    const keys = keysOf(c, own);
    const text = keys ? shown(keys) : "None";
    // Changed in place: drawing the list again would take the focus, which ends the recording.
    const record = button(text, () => {
      record.focus();
      [recording, note, record.textContent] = [c.id, "", "Press keys…"];
    }, "keys");
    record.setAttribute("aria-label", `Shortcut of ${c.title}: ${keys ? shown(keys) : "none"}`);
    record.dataset.key = c.id;
    record.onkeydown = (e) => {
      if (recording !== c.id) return;
      e.preventDefault();
      e.stopPropagation();
      take(c, e, host);
    };
    record.onblur = () => {
      if (recording === c.id) [recording, record.textContent] = ["", text];
    };
    const reset = button("Reset", () => {
      const next = { ...mine };
      delete next[c.id];
      setSetting("keys", next);
    });
    reset.setAttribute("aria-label", `Reset the shortcut of ${c.title}`);
    reset.hidden = mine[c.id] === undefined;
    line.append(element("span", c.title), element("span", "", "space"), reset, record);
    lines.append(line);
  }
}

function redraw(host: HTMLElement) {
  const at = (document.activeElement as HTMLElement | null)?.dataset.key;
  host.replaceChildren();
  shortcuts(host);
  if (at) host.querySelector<HTMLElement>(`[data-key="${CSS.escape(at)}"]`)?.focus();
}

/** The owner's own shortcuts, without what plugins set: only these are saved. */
const ownKeys = () => (check(settingsList.find((s) => s.key === "keys")!, stored("keys")) ? {} : (stored("keys") as Record<string, string>));

async function take(c: Command, e: KeyboardEvent, host: HTMLElement) {
  const own = { ...ownKeys() }, all = setting<Record<string, string>>("keys", {});
  const keys = pressed(e);
  if (!keys) return; // a modifier alone
  const done = (said = "") => ((recording = ""), (note = said), redraw(host));
  if (keys === "escape") return done();
  if (keys === "delete") own[c.id] = "";
  else if (!parseShortcut(keys, c.id.startsWith("tasks."))) return done("A shortcut needs Ctrl or Alt, or is a function key.");
  else if (reserved.includes(keys)) return done(`${shown(keys)} is kept by Windows or by text fields.`);
  else {
    const other = commands.find((o) => o.id !== c.id && keysOf(o, { ...all, ...own }) === keys);
    recording = "";
    if (other) {
      if (!(await confirm("Shortcut in use", `${shown(keys)} is already used by “${other.title}”. Take it?`, "Take it"))) return done();
      own[other.id] = "";
    }
    own[c.id] = keys;
  }
  done(keys !== "delete" && !allowed(keys, "terminal") ? "In a terminal this one goes to the shell." : "");
  await setSetting("keys", own);
}

// MARK: themes

const labels: Record<string, string> = {
  window: "Window", bg: "Panels, terminal, code", card: "Cards", inset: "Text fields", line: "Borders", selected: "Selected rows", focus: "Focused border",
  primary: "Titles", text: "Body, terminal, code", secondary: "Small text", accent: "Accent", error: "Red", orange: "Orange", yellow: "Yellow",
  green: "Green", teal: "Teal", blue: "Blue", purple: "Purple", keyword: "Keywords", string: "Strings", number: "Numbers", type: "Types",
  tag: "Tags and JSON keys", attribute: "Attributes", comment: "Comments, line numbers", selection: "Selection",
};

const saveThemes = (list: Palette[]) => setSetting("customThemes", list.length ? list : null);

async function add(theme: Omit<Palette, "id">) {
  const id = crypto.randomUUID();
  await saveThemes([...custom(), { ...theme, id }]);
  await select(id);
}

function themeGallery(host: HTMLElement) {
  const gallery = element("div", "", "gallery");
  const tile = (id: string, name: string, p?: Palette) => {
    const b = button("", () => select(id), "tile");
    b.dataset.key = `theme-${id}`;
    b.setAttribute("aria-pressed", String(chosen() === id));
    // A small window in the theme's own colors, as the Mac app's ThemeTile draws it.
    const of = p ?? current();
    const line = (...bars: [Parameters<typeof color>[1], number][]) => {
      const row = element("span");
      for (const [slot, width] of bars) {
        const bar = element("i");
        bar.style.background = color(of, slot);
        bar.style.width = `${width}px`;
        row.append(bar);
      }
      return row;
    };
    const sample = element("span", "", "sample");
    sample.style.background = color(of, "window");
    const rail = element("span");
    rail.append(line(["accent", 24]), line(["secondary", 30]), line(["secondary", 20]));
    const page = element("span");
    page.style.background = color(of, "bg");
    page.append(line(["keyword", 18], ["text", 34]), line(["type", 26], ["string", 30]), line(["number", 12], ["comment", 48]));
    sample.append(rail, page);
    b.append(sample, name);
    gallery.append(b);
  };
  tile("system", "Follow Windows");
  for (const p of themes()) tile(p.id, p.name, p);

  const file = element("input");
  file.type = "file";
  file.hidden = true;
  file.onchange = async () => {
    const picked = file.files?.[0];
    if (!picked) return;
    try {
      await add(readTheme(await picked.text(), picked.name.replace(/\.[^.]*$/, "")));
    } catch (e) {
      await fail(`${picked.name}: ${(e as Error).message}`);
    }
  };
  const actions = element("div", "", "row");
  const action = (label: string, f: () => unknown) => {
    const b = button(label, f);
    b.dataset.key = label;
    actions.append(b);
  };
  const p = current();
  action("New Theme", () => add({ name: `${p.name} copy`, dark: p.dark, colors: Object.fromEntries(slots.map((s) => [s, color(p, s)])) }));
  action("Import…", () => file.click());
  action("Export…", async () => {
    const path = await save({ defaultPath: `${p.name || "Theme"}.json`, filters: [{ name: "Theme", extensions: ["json"] }] });
    if (path) await run("export_theme", { path, text: JSON.stringify(p, null, 2) });
  });
  host.append(element("h3", "Themes"), gallery, actions, file);

  const own = custom().find((t) => t.id === chosen());
  if (!own) return;
  const change = (part: Partial<Palette>) => saveThemes(custom().map((t) => (t.id === own.id ? { ...t, ...part } : t)));
  const head = element("div", "", "row");
  const name = element("input");
  name.value = own.name;
  name.dataset.key = "theme-name";
  name.setAttribute("aria-label", "Theme name");
  name.onchange = () => change({ name: name.value });
  const dark = element("select");
  dark.append(new Option("Dark", "dark"), new Option("Light", "light"));
  dark.value = own.dark ? "dark" : "light";
  dark.dataset.key = "theme-dark";
  dark.setAttribute("aria-label", "Appearance");
  dark.onchange = () => change({ dark: dark.value === "dark" });
  const remove = button("Delete…", async () => {
    if (!(await confirm(`Delete the theme "${own.name}"?`, "This can't be undone.", "Delete"))) return;
    await select("system");
    await saveThemes(custom().filter((t) => t.id !== own.id));
  });
  remove.dataset.key = "theme-delete";
  head.append(name, dark, remove);
  const colors = element("div", "", "colors");
  for (const slot of slots) {
    const label = element("label", "", "check");
    const input = element("input");
    input.type = "color";
    input.value = color(own, slot).toLowerCase();
    input.dataset.key = `color-${slot}`;
    input.onchange = () => change({ colors: { ...own.colors, [slot]: input.value.toUpperCase() } });
    label.append(input, labels[slot]);
    colors.append(label);
  }
  host.append(head, colors);
}

// MARK: advanced

let file = "";

function advanced(host: HTMLElement) {
  const where = element("p", file, "fact");
  if (!file) invoke<string>("settings_file").then((f) => (where.textContent = file = f), (e) => (where.textContent = String(e)));
  const open = button("Show settings.json", async () => run("reveal", { path: await invoke<string>("settings_file") }));
  open.dataset.key = "open";
  host.append(where, open, element("h3", "Problems"));
  const problems = settingsList.flatMap((s) => {
    const value = stored(s.key);
    const wrong = value === undefined ? null : check(s, value);
    return wrong ? [`${s.key} ${wrong}.`] : [];
  });
  host.append(...(problems.length ? problems.map((p) => element("p", p, "problem")) : [element("p", "Everything in settings.json can be used.", "fact")]));
  const reset = button("Reset all settings…", async () => {
    if (!(await confirm("Reset all settings?", "Every setting goes back to its default. Your themes and projects are kept.", "Reset all"))) return;
    for (const key of [...settingsList.map((s) => s.key), "theme"]) if (stored(key) !== undefined) await setSetting(key, null);
  });
  reset.dataset.key = "reset-all";
  host.append(reset);
}
