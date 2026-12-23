import { invoke } from "@tauri-apps/api/core";
import { type EditorState, type StateEffect, type Text, type TransactionSpec } from "@codemirror/state";
import { EditorView, keymap } from "@codemirror/view";
import { openSearchPanel } from "@codemirror/search";
import { type View, app } from "./app";
import { changes } from "./changes";
import {
  changeMarks, compare, diffPart, fromSettings, indent, indentPart, indentation, languageOf, languagePart, languages, maxBytes, newState,
  numbers, numbersPart, settingsPart, tidy,
} from "./code-editor";
import { type Marks, QuickOpen, Search, Tree, fileIcon } from "./code-side";
import { askText, choose, popup } from "./code-ui";
import { addCommands } from "./commands";
import type { Project } from "./model";
import { onSettings, setSetting, setting } from "./settings";
import { icon } from "./icons";
import { button, confirm, element, fail, iconButton, run } from "./ui";
import "./code.css";

/** One open file. Its editor state holds the text, the cursor and the undo history. */
interface OpenFile {
  project: string;
  path: string;
  /** What reading it gave. Only "text" has a state. */
  kind: "loading" | "text" | "large" | "binary" | "missing";
  state?: EditorState;
  /** The text on disk the edits are based on, and the document that holds it. */
  base: string;
  saved?: Text;
  stamp?: string | null;
  size?: number;
  /** Opened although over the size limit. */
  anyway?: boolean;
  dirty: boolean;
  /** The file changed on disk under unsaved edits. */
  conflict?: boolean;
  saving?: boolean;
  /** The last save did not work: no autosave until one does. */
  failed?: boolean;
  indent: { spaces: boolean; size: number };
  language: string;
  scroll?: StateEffect<unknown>;
  /** A place to go to once the text is there. */
  goto?: { line: number; column: number; length: number };
  timer?: number;
  /** Opened by a single click: the next such click takes its place. */
  preview?: boolean;
  /** HEAD's text, or null where git has none, and what it was read for. */
  head: string | null;
  headFor?: string;
  /** The lines the changes against HEAD start on. */
  changes: number[];
  comparing?: boolean;
  marking?: number;
}

type Side = "Files" | "Search" | "Changes";
/** What the tab remembers for each project, until the app quits. */
interface Tabs { open: OpenFile[]; active?: OpenFile; recent: string[] }

const projects = new Map<string, Tabs>();
const tabsOf = (project: string) => {
  let t = projects.get(project);
  if (!t) projects.set(project, (t = { open: [], recent: [] }));
  return t;
};
const nameOf = (path: string) => path.slice(path.lastIndexOf("/") + 1);

let project: Project | undefined;
let side: Side = "Files";
let editor: EditorView | undefined;
/** git's view of the shown project: changed files, and the old names of renamed ones. */
let gitFiles: Marks = new Map();
let gitOld = new Map<string, string>();
/** The file whose state the editor holds. */
let inEditor: OpenFile | undefined;

const current = () => (project ? tabsOf(project.id).active : undefined);
const onScreen = () => !!root.parentElement && !root.parentElement.hidden;

// MARK: the frame

const root = element("div", "", "code");
const switcher = element("div", "", "code-switch");
const left = element("div", "", "code-side");
const right = element("div", "", "code-main");
const changesHost = element("div", "", "code-changes");
const tabBar = element("div", "", "code-tabs");
const bar = element("div", "", "code-bar");
const area = element("div", "", "code-area");
const crumbs = element("div", "", "code-crumbs");
const gitBar = element("div", "", "code-gitbar");
crumbs.role = "navigation";
crumbs.setAttribute("aria-label", "Path of the file");
const notice = element("div", "", "code-notice");
const status = element("div", "", "code-status");
tabBar.setAttribute("role", "toolbar");
tabBar.setAttribute("aria-label", "Open files");
bar.setAttribute("role", "alert");

const tree = new Tree({
  open: (path, keep) => open(project!.id, path, undefined, !keep),
  active: () => current()?.path,
  renamed: (from, to) => renamed(project!.id, from, to),
  deleted: (path) => tabsOf(project!.id).open.filter((f) => within(f.path, path)).forEach(drop),
  unsaved: (path) => tabsOf(project!.id).open.filter((f) => f.dirty && within(f.path, path)).length,
});
const searching = new Search((path, line, column, length, keep) => open(project!.id, path, { line, column, length }, !keep));
const quick = new QuickOpen((path) => open(project!.id, path), () => tabsOf(project!.id).recent);

const sides = ["Files", "Search", "Changes"] as const;
const sideButtons = sides.map((name) => button(name, () => setSide(name)));
switcher.append(...sideButtons);
const column = element("div", "", "code-column");
column.append(switcher, left);
right.append(tabBar, crumbs, bar, gitBar, area, notice, status);
root.append(column, right, changesHost);

function setSide(to: Side) {
  if (side === "Changes" && to !== "Changes") changes.hide?.();
  side = to;
  drawSide();
  if (to === "Search") searching.focus();
  if (to !== "Changes") void checkDisk();
}

function drawSideLabel() {
  sideButtons[2].replaceChildren("Changes", ...(gitFiles.size ? [element("span", `${gitFiles.size}`, "code-badge")] : []));
  sideButtons[2].setAttribute("aria-label", gitFiles.size ? `Changes, ${gitFiles.size} changed files` : "Changes");
}

function drawSide() {
  sideButtons.forEach((b) => b.setAttribute("aria-pressed", String(sides[sideButtons.indexOf(b)] === side)));
  drawSideLabel();
  // The changes have their own list and diff, so they get the editor's room too.
  root.classList.toggle("changes", side === "Changes");
  changesHost.hidden = side !== "Changes";
  left.hidden = right.hidden = side === "Changes";
  if (!project) return;
  tree.show(project); // also while hidden: the tabs' menus and the reveal of a file go by it
  if (side === "Changes") return void changes.show(project, changesHost);
  const panel = side === "Files" ? tree.host : searching.host;
  if (left.firstChild !== panel) left.replaceChildren(panel);
  if (side === "Search") searching.show(project);
}

// MARK: tabs and files

/** `preview`: a look at a file, in a tab that the next look replaces. */
function open(projectId: string, path: string, at?: OpenFile["goto"], preview = false) {
  const tabs = tabsOf(projectId);
  let f = tabs.open.find((f) => f.path === path);
  if (!f) {
    f = { project: projectId, path, kind: "loading", base: "", dirty: false, indent: { spaces: true, size: 4 }, language: "", head: null, changes: [], preview };
    const old = preview ? tabs.open.findIndex((o) => o.preview) : -1;
    if (old < 0) tabs.open.push(f);
    else {
      clearTimeout(tabs.open[old].timer);
      tabs.open.splice(old, 1, f);
    }
    void load(f);
  } else if (!preview) f.preview = false;
  if (at) f.goto = at;
  tabs.recent = [path, ...tabs.recent.filter((p) => p !== path)].slice(0, 20);
  activate(f, !preview);
}

function keep(f: OpenFile) {
  if (!f.preview) return;
  f.preview = false;
  drawTabs();
}

function activate(f: OpenFile, focus = true) {
  const tabs = tabsOf(f.project);
  if (tabs.active !== f && tabs.active) autosave(tabs.active, "onFocusChange");
  tabs.active = f;
  if (project?.id !== f.project) return;
  draw();
  // A look from the tree or the results leaves the keyboard there.
  if (focus && f.state && onScreen()) editor!.focus();
  tree.reveal(f.path);
  void checkDisk();
}

interface Read { kind: OpenFile["kind"]; text?: string; stamp?: string | null; size?: number }
const read = (f: OpenFile) =>
  invoke<Read>("code_read", { project: f.project, path: f.path, max: f.anyway ? Number.MAX_SAFE_INTEGER : maxBytes() });
const isOpen = (f: OpenFile) => projects.get(f.project)?.open.includes(f);

/** Reads a file and makes its editor state. */
async function load(f: OpenFile) {
  let got: Read;
  try {
    got = await read(f);
  } catch (error) {
    await fail(error);
    got = { kind: "missing" };
  }
  if (!isOpen(f)) return;
  take(f, got);
  if (current() === f) draw();
}

/** Puts what was read into the file's tab. */
function take(f: OpenFile, got: Read) {
  f.kind = got.kind;
  f.stamp = got.stamp;
  f.size = got.size;
  f.conflict = false;
  if (got.kind !== "text") {
    if (inEditor === f) inEditor = undefined;
    f.state = undefined;
    f.dirty = false;
    return;
  }
  const text = got.text!;
  f.base = text;
  if (f.state && f.state.sliceDoc() === text) {
    f.saved = f.state.doc;
  } else if (f.state && f.state.lineBreak === newState(text, f.indent, []).lineBreak) {
    // Changed on disk: one step in the history, so undo brings the old text back.
    const at = f.state.selection.main.head;
    const insert = f.state.toText(text);
    apply(f, { changes: { from: 0, to: f.state.doc.length, insert }, selection: { anchor: Math.min(at, insert.length) } });
    f.saved = f.state!.doc;
  } else {
    f.indent = indentation(text);
    f.state = newState(text, f.indent, extensions(f));
    f.saved = f.state.doc;
    if (inEditor === f) inEditor = undefined;
    f.comparing = false;
    apply(f, { effects: numbersPart.reconfigure(numbers(f.state)) });
    void setLanguage(f, languageOf(nameOf(f.path))?.name ?? "");
  }
  f.dirty = false;
  drawMarks(f);
}

/** Changes a file's state, whether or not the editor shows it. */
function apply(f: OpenFile, spec: TransactionSpec) {
  if (inEditor === f) editor!.dispatch(spec);
  else if (f.state) f.state = f.state.update(spec).state;
}

async function setLanguage(f: OpenFile, name: string) {
  const found = languages.find((l) => l.name === name);
  f.language = found?.name ?? "";
  const support = await found?.load().catch(() => undefined);
  if (f.language === (found?.name ?? "")) apply(f, { effects: languagePart.reconfigure(support ?? []) });
  if (current() === f) drawStatus();
}

/** What each file's editor reports. It looks the file up, as a rename changes its path. */
function extensions(f: OpenFile) {
  return [
    keymap.of([{ key: "Mod-s", preventDefault: true, run: () => (void save(f), true) }]),
    EditorView.updateListener.of((u) => {
      f.state = u.state;
      if (u.docChanged) {
        const dirty = !u.state.doc.eq(f.saved!);
        if (dirty !== f.dirty) {
          f.dirty = dirty;
          if (dirty) f.preview = false;
          drawTabs();
        }
        clearTimeout(f.marking);
        f.marking = setTimeout(() => drawMarks(f), 300);
        clearTimeout(f.timer);
        if (dirty && setting<string>("editor.autosave", "off") === "afterDelay") {
          f.timer = setTimeout(() => autosave(f, "afterDelay"), setting("editor.autosaveDelay", 1000));
        }
      }
      if (u.focusChanged && !u.view.hasFocus) autosave(f, "onFocusChange");
      if (u.selectionSet || u.docChanged) {
        const line = (s: EditorState) => s.doc.lineAt(s.selection.main.head).number;
        if (setting<string>("editor.lineNumbers", "on") === "relative" && line(u.state) !== line(u.startState)) {
          queueMicrotask(() => apply(f, { effects: numbersPart.reconfigure(numbers(f.state!)) }));
        }
        drawCursor();
      }
    }),
  ];
}

// MARK: saving

function autosave(f: OpenFile, mode: string) {
  if (setting<string>("editor.autosave", "off") === mode && f.dirty && !f.conflict && !f.failed && isOpen(f)) void save(f);
}

/** Writes the file. False when it was not written: it changed under the edits (then the bar asks) or writing failed. */
async function save(f: OpenFile, overwrite = false): Promise<boolean> {
  if (!f.state || f.saving) return false;
  f.saving = true;
  const edits = tidy(f.state);
  if (edits.length) apply(f, { changes: edits });
  const doc = f.state.doc;
  try {
    const text = f.state.sliceDoc();
    const got = await invoke<{ kind: "saved" | "conflict"; stamp?: string }>("code_save", {
      project: f.project, path: f.path, text, base: overwrite ? null : f.base,
    });
    if (got.kind === "conflict") {
      f.conflict = true;
      return false;
    }
    f.base = text;
    f.saved = doc;
    f.stamp = got.stamp;
    f.kind = "text";
    f.conflict = f.failed = false;
    f.dirty = !f.state!.doc.eq(doc); // what was typed since stays unsaved
    return true;
  } catch (error) {
    f.failed = true;
    await fail(error);
    return false;
  } finally {
    f.saving = false;
    if (current() === f) draw();
    else drawTabs();
  }
}

/** Settles a conflict with the text on disk. Undo brings the edits back. */
async function takeDisk(f: OpenFile) {
  const got = await read(f).catch((e) => void fail(e));
  if (!got) return;
  take(f, got);
  draw();
}

/** Closes a tab, asking first when that would lose unsaved edits. */
async function close(f: OpenFile) {
  if (f.dirty) {
    const answer = await choose(`Save your changes to ${nameOf(f.path)}?`, "They are lost if you close it without saving.", ["Save", "Don't save", "Cancel"]);
    if (answer === "Save") {
      if (!(await save(f))) return activate(f);
    } else if (answer !== "Don't save") return;
  }
  drop(f);
}

function drop(f: OpenFile) {
  const tabs = tabsOf(f.project);
  const i = tabs.open.indexOf(f);
  if (i < 0) return;
  clearTimeout(f.timer);
  tabs.open.splice(i, 1);
  if (tabs.active === f) tabs.active = tabs.open[Math.min(i, tabs.open.length - 1)];
  if (inEditor === f) inEditor = undefined;
  if (project?.id === f.project) draw();
}

const within = (path: string, folder: string) => path === folder || path.startsWith(`${folder}/`);

/** Takes along what is open in a renamed file or folder: unsaved edits and their history. */
function renamed(projectId: string, from: string, to: string) {
  for (const f of tabsOf(projectId).open) {
    if (!within(f.path, from)) continue;
    f.path = to + f.path.slice(from.length);
    void setLanguage(f, languageOf(nameOf(f.path))?.name ?? "");
  }
  draw();
}

/** Names of the files with unsaved edits, in any project that is still there. */
export function hasUnsaved(): string[] {
  const known = new Set(app.projects().map((p) => p.id));
  return [...projects].filter(([id]) => known.has(id)).flatMap(([, t]) => t.open.filter((f) => f.dirty).map((f) => nameOf(f.path)));
}

// MARK: the disk

let checking = false;
/** Agents edit files all the time: a clean open file is read again, one with unsaved edits gets the bar. */
async function checkDisk() {
  const p = project;
  if (!p || !onScreen() || checking) return;
  checking = true;
  try {
    const files = tabsOf(p.id).open.filter((f) => f.kind !== "loading");
    const stamps = files.length ? await invoke<(string | null)[]>("code_stamps", { project: p.id, paths: files.map((f) => f.path) }) : [];
    for (const [i, f] of files.entries()) {
      if (f.saving || (stamps[i] ?? undefined) === (f.stamp ?? undefined)) continue;
      const before = f.stamp;
      const got = await read(f);
      if (!isOpen(f) || f.saving || f.stamp !== before) continue;
      if (got.kind === "text" && got.text === f.base && f.kind === "text") {
        f.stamp = got.stamp;
        f.conflict = false;
      } else if (f.dirty) {
        f.conflict = true;
        f.stamp = got.stamp;
      } else take(f, got);
      if (current() === f) draw();
    }
    if (side === "Files" && project === p) await tree.refresh();
    if (project === p) await checkGit(p);
  } catch {
    // The project or its folder is gone; reading a file says so.
  } finally {
    checking = false;
  }
}

// MARK: drawing

function draw() {
  drawTabs();
  drawEditor();
}

function drawTabs() {
  if (!project) return;
  const tabs = tabsOf(project.id);
  const focused = (document.activeElement as HTMLElement | null)?.dataset.tabKey;
  tabBar.replaceChildren(
    ...tabs.open.map((f) => {
      const item = element("span", "", "code-tab");
      const name = button(nameOf(f.path), () => activate(f), f.preview ? "code-preview" : "");
      name.ondblclick = () => keep(f);
      name.title = f.path;
      name.dataset.tabKey = f.path;
      if (f === tabs.active) name.setAttribute("aria-current", "true");
      // A dot marks unsaved edits; it turns into the close button under the pointer.
      const x = button("", () => close(f), f.dirty ? "code-x code-unsaved" : "code-x");
      const shut = element("span", "", "shut");
      shut.append(icon("close"));
      x.append(...(f.dirty ? [element("span", "●", "dot")] : []), shut);
      const mark = gitFiles.get(f.path);
      if (mark) name.classList.add(`code-mark-${mark}`);
      x.setAttribute("aria-label", `Close ${nameOf(f.path)}${f.dirty ? ", unsaved" : ""}`);
      item.append(fileIcon(nameOf(f.path)), name, x);
      item.onclick = (e) => e.target === item && activate(f);
      item.onauxclick = (e) => e.button === 1 && close(f);
      item.oncontextmenu = (e) =>
        popup(e, [
          ...(f.preview ? [["Keep open", () => keep(f)] as [string, () => unknown]] : []),
          ["Close", () => close(f)],
          ["Close others", () => closeAll(f)],
          ["Close all", () => closeAll()],
          null,
          ...tree.fileItems(f.path),
        ]);
      return item;
    }),
  );
  tabBar.hidden = !tabs.open.length;
  if (focused) tabBar.querySelector<HTMLElement>(`[data-tab-key="${CSS.escape(focused)}"]`)?.focus();
}

async function closeAll(keep?: OpenFile) {
  for (const f of [...tabsOf(project!.id).open]) if (f !== keep) await close(f);
}

function drawEditor() {
  const f = current();
  const shown = f?.kind === "text" ? f : undefined;
  if (inEditor && inEditor !== shown && editor) inEditor.scroll = editor.scrollSnapshot();
  area.hidden = status.hidden = !shown;
  drawCrumbs(f);
  drawGitBar();
  notice.hidden = !!shown;
  if (shown) {
    editor ??= new EditorView({ parent: area });
    if (inEditor !== shown) {
      inEditor = shown;
      editor.setState(shown.state!);
      if (shown.scroll) editor.dispatch({ effects: shown.scroll });
    }
    goPending(shown);
  } else {
    inEditor = undefined;
    drawNotice(f);
  }
  bar.hidden = !shown?.conflict;
  if (shown?.conflict) {
    bar.replaceChildren(
      element("span", `${nameOf(shown.path)} changed on disk while you had unsaved edits.`),
      button("Overwrite", () => save(shown, true)),
      button("Reload", () => takeDisk(shown)),
    );
  }
  drawStatus();
}

function drawNotice(f?: OpenFile) {
  if (!f) {
    notice.replaceChildren(icon("doc"), element("p", "No file open."), button("Go to File…", () => project && quick.show(project)));
  } else if (f.kind === "large") {
    const mb = ((f.size ?? 0) / 1e6).toFixed(1);
    notice.replaceChildren(
      element("p", `Too large to open: ${mb} MB, the limit is ${setting("editor.maxFileSizeMB", 2)} MB`),
      button("Open Anyway", () => ((f.anyway = true), (f.kind = "loading"), draw(), load(f))),
    );
  } else {
    notice.replaceChildren(element("p", { loading: "Loading…", binary: "Binary file", missing: "Cannot read this file", text: "" }[f.kind]));
  }
}

function goPending(f: OpenFile) {
  const at = f.goto;
  if (!at || !onScreen()) return;
  f.goto = undefined;
  const doc = editor!.state.doc;
  const line = doc.line(Math.min(Math.max(at.line, 1), doc.lines));
  const from = Math.min(line.from + at.column, line.to);
  editor!.dispatch({
    selection: { anchor: from, head: Math.min(from + at.length, line.to) },
    effects: EditorView.scrollIntoView(from, { y: "center" }),
  });
  if (!f.preview) editor!.focus();
}

const cursor = element("span");
function drawCursor() {
  const state = current()?.state;
  if (!state) return;
  const head = state.selection.main.head;
  const line = state.doc.lineAt(head);
  cursor.textContent = `Ln ${line.number}, Col ${head - line.from + 1}`;
}

function select(label: string, options: [string, string][], value: string, change: (v: string) => unknown) {
  const s = element("select");
  s.setAttribute("aria-label", label);
  s.title = label;
  s.append(...options.map(([v, text]) => new Option(text, v)));
  s.value = value;
  s.onchange = () => change(s.value);
  return s;
}

function drawStatus() {
  const f = current();
  if (!f?.state || f.kind !== "text") return;
  const i = f.indent.spaces ? `${f.indent.size}` : "tabs";
  const sizes = [...new Set([2, 4, 8, ...(f.indent.spaces ? [f.indent.size] : [])])].sort((a, b) => a - b);
  const changed = element("span", "", "changed");
  changed.append(icon("plusminus"), gitFiles.size ? `${gitFiles.size} changed` : "No changes");
  status.replaceChildren(
    changed,
    element("span", f.dirty ? "Unsaved, Ctrl+S to save" : "", "code-unsaved"),
    element("span", "", "space"),
    cursor,
    element("span", f.state.lineBreak === "\r\n" ? "CRLF" : "LF"),
    select("Indentation of this file", [...sizes.map((n): [string, string] => [`${n}`, `Spaces: ${n}`]), ["tabs", "Tabs"]], i, (v) => {
      f.indent = v === "tabs" ? { spaces: false, size: setting("editor.tabSize", 4) } : { spaces: true, size: Number(v) };
      apply(f, { effects: indentPart.reconfigure(indent(f.indent)) });
    }),
    select("Language of this file", [["", "Plain text"], ...languages.map((l): [string, string] => [l.name, l.name])], f.language, (v) => setLanguage(f, v)),
  );
  drawCursor();
}

// MARK: git

function drawCrumbs(f?: OpenFile) {
  crumbs.hidden = !f;
  const parts = f?.path.split("/") ?? [];
  crumbs.replaceChildren(
    ...parts.flatMap((part, i) => {
      const path = parts.slice(0, i + 1).join("/");
      const b = button(part, () => {
        setSide("Files");
        tree.reveal(path);
      });
      b.title = "Show in the file tree";
      return i ? [icon("right"), b] : [b];
    }),
  );
}

let barShows = "";
/** Above a file that differs from HEAD. Drawn only when it changes, so that focus stays on its buttons. */
function drawGitBar() {
  const f = current();
  const on = f?.kind === "text" && f.head !== null && (f.comparing || f.changes.length > 0 || gitFiles.get(f.path) === "M");
  gitBar.hidden = !on;
  const now = on ? `${f.project}\n${f.path}\n${f.comparing}` : "";
  if (now === barShows) return;
  barShows = now;
  if (!on) return gitBar.replaceChildren();
  const name = nameOf(f.path);
  gitBar.classList.toggle("comparing", !!f.comparing);
  // The arrows are Windows' own: the editor compares in one column.
  gitBar.replaceChildren(
    icon(f.comparing ? "columns" : "plusminus"),
    element("span", f.comparing ? `${name}: your file, with what HEAD had` : `${name} differs from HEAD`, "what"),
    ...(f.comparing
      ? [iconButton("up", "Previous change (Shift+F7)", () => step(-1)), iconButton("down", "Next change (F7)", () => step(1)), button("Back to the editor", toggleCompare, "primary")]
      : [button("Compare with HEAD", toggleCompare), button("Revert file to HEAD…", revertToHead)]),
  );
}

function drawMarks(f: OpenFile) {
  if (!f.state) return;
  const { effects, starts } = changeMarks(f.state, f.head);
  f.changes = starts;
  apply(f, { effects });
  if (current() === f) drawGitBar();
}

/** git's marks for the project, and HEAD's text of the file that is shown. */
async function checkGit(p: Project) {
  const got = await invoke<{ changes?: { group: string; path: string; letter: string; old?: string }[] }>("git_changes", { id: p.id, branch: false }).catch(() => undefined);
  if (project !== p) return;
  const found: Marks = new Map();
  gitOld = new Map();
  const rank = ["M", "U", "A", "D"];
  for (const c of got?.changes ?? []) {
    const mark = c.group === "untracked" ? "U" : c.letter === "D" || c.letter === "A" ? c.letter : "M";
    if (rank.indexOf(mark) >= rank.indexOf(found.get(c.path) ?? "M")) found.set(c.path, mark);
    if (c.old) gitOld.set(c.path, c.old);
  }
  gitFiles = tree.marks = found;
  drawSideLabel();
  drawTabs();
  drawStatus();
  if (side === "Files") tree.redraw();
  const f = current();
  if (!f || f.kind !== "text") return;
  const mark = found.get(f.path);
  const key = `${!!got?.changes} ${mark} ${f.stamp}`;
  if (key === f.headFor) return drawGitBar();
  let head: string | null = null;
  if (got?.changes && mark !== "U" && mark !== "A") {
    // The staged side of a diff: its old half is HEAD's.
    const diff = await invoke<{ old?: string }>("git_diff", { id: p.id, group: "staged", path: f.path, old: gitOld.get(f.path) ?? null }).catch(() => undefined);
    head = diff?.old || null;
  }
  f.headFor = key;
  f.head = head;
  if (f.comparing) apply(f, { effects: diffPart.reconfigure(head === null ? [] : compare(head)) });
  if (head === null) f.comparing = false;
  drawMarks(f);
}

function toggleCompare() {
  const f = current();
  if (!f || f.head === null) return;
  f.comparing = !f.comparing;
  apply(f, { effects: diffPart.reconfigure(f.comparing ? compare(f.head) : []) });
  barShows = "";
  drawGitBar();
  gitBar.querySelector<HTMLElement>(f.comparing ? "button.primary" : "button")?.focus();
}

/** Moves to the next or previous change, around the ends. */
function step(by: 1 | -1) {
  const f = current();
  if (!f?.changes.length || inEditor !== f) return;
  const at = editor!.state.doc.lineAt(editor!.state.selection.main.head).number;
  const to = by > 0 ? (f.changes.find((n) => n > at) ?? f.changes[0]) : ([...f.changes].reverse().find((n) => n < at) ?? f.changes[f.changes.length - 1]);
  f.goto = { line: to, column: 0, length: 0 };
  f.preview = false;
  drawTabs();
  goPending(f);
}

async function revertToHead() {
  const f = current();
  if (!f) return;
  const text = `Every change to it since the last commit is lost${f.dirty ? ", unsaved ones too (Ctrl+Z in the editor brings those back)" : ""}.`;
  if (!(await confirm(`Revert “${nameOf(f.path)}” to HEAD?`, text, "Revert"))) return;
  if ((await run("code_revert", { project: f.project, path: f.path })) === undefined) return;
  f.comparing = false;
  apply(f, { effects: diffPart.reconfigure([]) });
  await takeDisk(f);
  await checkDisk();
}

// MARK: the tab

export const code: View = {
  show(p, host) {
    if (!root.parentElement) host.append(root);
    const other = project?.id !== p.id;
    if (other) gitFiles = tree.marks = new Map();
    project = p;
    drawSide();
    if (other || inEditor !== current() || !tabBar.childElementCount) draw();
    else if (current()?.goto) goPending(current()!);
    void checkDisk();
  },
  hide() {
    const f = current();
    if (f) autosave(f, "onFocusChange");
    if (inEditor && editor) inEditor.scroll = editor.scrollSnapshot();
    if (side === "Changes") changes.hide?.();
    // Back on the tab the editor is filled again, which puts the scroll back.
    inEditor = undefined;
  },
};

/** Opens a file, given by its path in the project's folder. */
export function openFile(projectId: string, path: string, line?: number) {
  if (side === "Changes") setSide("Files");
  open(projectId, path, line ? { line, column: 0, length: 0 } : undefined);
}

addEventListener("focus", () => void checkDisk());
addEventListener("blur", () => {
  const f = current();
  if (f) autosave(f, "onFocusChange");
});
setInterval(() => void checkDisk(), 3000);
root.addEventListener("keydown", (e) => {
  const f = current();
  if ((e.ctrlKey || e.metaKey) && !e.shiftKey && e.key.toLowerCase() === "s" && !e.defaultPrevented && f && side !== "Changes") {
    e.preventDefault();
    void save(f);
  }
});
onSettings(() => {
  for (const tabs of projects.values()) {
    for (const f of tabs.open) {
      if (f.state) apply(f, { effects: [settingsPart.reconfigure(fromSettings()), numbersPart.reconfigure(numbers(f.state))] });
    }
  }
  if (project) tree.reload();
});

// MARK: commands

function goToLine() {
  askText("Go to line", "A line number, or line:column.", "Go", "", 0, (text) => {
    const found = /^\s*(\d+)\s*(?::\s*(\d+)\s*)?$/.exec(text);
    const f = current();
    if (!found || !+found[1] || found[2] === "0" || !f) throw "Type a line number, or line:column.";
    f.goto = { line: +found[1], column: Number(found[2] ?? 1) - 1, length: 0 };
    setTimeout(() => goPending(f));
  });
}

const zoom = (size: number | null) => setSetting("editor.fontSize", size && Math.min(72, Math.max(6, size)));
const show = (to: Side) => () => setSide(to);
const hasFile = () => onScreen() && !!current();

addCommands(
  {
    id: "code.quickOpen", title: "Go to File…", keys: "ctrl+p", when: () => !!app.current(),
    run: () => {
      const p = app.current()!;
      app.select(p.id, "Code");
      quick.show(p);
    },
  },
  { id: "code.searchInFiles", title: "Search in Files", keys: "ctrl+shift+f", when: onScreen, run: show("Search") },
  { id: "code.goToLine", title: "Go to Line", keys: "ctrl+g", when: () => hasFile() && side !== "Changes", run: goToLine },
  { id: "code.findInFile", title: "Find and Replace", when: () => hasFile() && !!inEditor, run: () => openSearchPanel(editor!) },
  { id: "code.showChanges", title: "Show Changes", keys: "ctrl+shift+g", when: onScreen, run: show("Changes") },
  { id: "code.showFiles", title: "Show Files", keys: "ctrl+shift+e", when: onScreen, run: show("Files") },
  { id: "code.toggleWordWrap", title: "Toggle Word Wrap", keys: "alt+z", when: onScreen, run: () => setSetting("editor.wordWrap", !setting("editor.wordWrap", false)) },
  { id: "code.fontIncrease", title: "Increase Editor Font Size", keys: "ctrl+=", when: onScreen, run: () => zoom(setting("editor.fontSize", 12.5) + 1) },
  { id: "code.fontDecrease", title: "Decrease Editor Font Size", keys: "ctrl+-", when: onScreen, run: () => zoom(setting("editor.fontSize", 12.5) - 1) },
  { id: "code.fontReset", title: "Reset Editor Font Size", keys: "ctrl+0", when: onScreen, run: () => zoom(null) },
  { id: "code.closeOthers", title: "Close Other Tabs", when: () => onScreen() && tabsOf(project!.id).open.length > 1, run: () => closeAll(current()) },
  { id: "code.keepPreview", title: "Keep Preview Tab", when: () => onScreen() && !!current()?.preview, run: () => keep(current()!) },
  { id: "code.nextChange", title: "Next Change", keys: "f7", when: () => hasFile() && !!current()!.changes.length, run: () => step(1) },
  { id: "code.previousChange", title: "Previous Change", keys: "shift+f7", when: () => hasFile() && !!current()!.changes.length, run: () => step(-1) },
  { id: "code.compareWithHead", title: "Compare with HEAD", when: () => hasFile() && current()!.head !== null, run: toggleCompare },
  { id: "code.revertToHead", title: "Revert File to HEAD", when: () => hasFile() && gitFiles.get(current()!.path) === "M", run: revertToHead },
  { id: "code.closeAll", title: "Close All Tabs", when: hasFile, run: () => closeAll() },
);
