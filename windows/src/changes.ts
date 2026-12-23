import { invoke } from "@tauri-apps/api/core";
import { LanguageDescription, syntaxHighlighting } from "@codemirror/language";
import { languages } from "@codemirror/language-data";
import { MergeView, getChunks, unifiedMergeView } from "@codemirror/merge";
import { EditorState } from "@codemirror/state";
import { EditorView, lineNumbers } from "@codemirror/view";
import { classHighlighter } from "@lezer/highlight";
import "./changes.css";
import { type View, app } from "./app";
import type { Project } from "./model";
import { type IconName, icon } from "./icons";
import { button, confirm, element, iconButton } from "./ui";

type Group = "staged" | "unstaged" | "untracked" | "branch";
interface Change { group: Group; path: string; letter: string; old?: string | null; added?: number; removed?: number; binary?: boolean }
interface List { note?: string; changes: Change[]; upstream?: boolean; ahead?: number; behind?: number; publish?: string; base?: string }
/** `hunks` holds [first line, lines] in the new text of each hunk of git's diff. */
interface Diff { old?: string; new?: string; notice?: string; hunks?: [number, number][] }
/** The diff on screen, inline or side by side. */
interface Shown { b: EditorView; path: string; scroller: HTMLElement; destroy(): void }

const sides: Record<Group, string> = {
  staged: "last commit → staged",
  unstaged: "staged → your file",
  untracked: "new file",
  branch: "branch point → your file",
};

const root = element("div", "", "changes");
const split = element("div", "", "split");
const side = element("aside");
const sync = element("div", "", "sync");
const distance = element("span");
const error = element("p", "", "error");
error.setAttribute("role", "alert");
const files = element("div", "", "files");
const form = element("form", "", "commit");
const message = element("textarea");
message.rows = 3;
message.placeholder = "Message: the first line is the title";
message.setAttribute("aria-label", "Commit message");
const commitButton = element("button", "Commit", "primary");
form.append(message, commitButton);
const diff = element("section");
const bar = element("div", "", "bar");
const name = element("strong");
const which = element("small");
const openButton = button("Open file", () => project && picked && app.openFile(project, picked.path));
const at = element("small");
const previous = iconButton("up", "Previous change (Shift+F7)", () => step(-1));
const next = iconButton("down", "Next change (F7)", () => step(1));
const sideButton = button("Side by side", () => setInline(false));
const inlineButton = button("Inline", () => setInline(true));
const hunkButtons = {
  stage: button("Stage this hunk", () => hunk(false)),
  unstage: button("Unstage this hunk", () => hunk(false)),
  revert: button("Revert this hunk…", () => hunk(true)),
};
bar.append(name, which, element("span", "", "space"), at, previous, next, hunkButtons.stage, hunkButtons.unstage, hunkButtons.revert, sideButton, inlineButton, openButton);
const notice = element("p", "", "notice");
const editor = element("div", "", "editor");
diff.append(bar, notice, editor);

let project: Project | undefined;
let folder = "";
let list: List | undefined;
let picked: Change | undefined;
let view: Shown | undefined;
let found: Diff = {};
/** Kept while the app runs. */
let inline = false;
/** The change the diff is on, and the hunk of git's diff that holds it. */
let change = 0;
let hunkAt = -1;
let branch = false;
/** What the editor shows, so that a refresh leaves an unchanged diff and its scroll alone. */
let shownDiff = "";
let drawn = "";
let busy = false;
/** A newer request makes older answers stale. */
let reading = 0;
let comparing = 0;
/** Unfinished messages, by project. */
const messages = new Map<string, string>();

const syncButtons = (["fetch", "pull", "push"] as const).map((what) =>
  button(what[0].toUpperCase() + what.slice(1), () => act("git_sync", { what })),
);
syncButtons[1].title = "Pull, fast forward only";
sync.append(distance, element("span", "", "space"), ...syncButtons);
const compare = element("label", "Compare with", "compare");
const base = element("select");
base.append(new Option("Last commit"), new Option("Branch point"));
base.onchange = () => {
  branch = base.selectedIndex === 1;
  list = picked = undefined;
  drawn = error.textContent = "";
  draw();
  showDiff();
  refresh();
};
compare.append(base);
const about = element("small", "", "about");
side.append(compare, about, sync, error, files, form);
split.append(side, diff);
root.append(split);

export const changes: View = {
  show(p, host) {
    if (root.parentElement !== host) host.replaceChildren(root);
    const at = `${p.id}\n${p.worktree ?? p.path}`;
    project = p;
    if (at !== folder) {
      folder = at;
      list = picked = undefined;
      drawn = error.textContent = "";
      message.value = messages.get(p.id) ?? "";
      draw();
      showDiff();
    }
    refresh();
  },
};

// Shown and on screen: the owner may come back from a terminal or another editor.
addEventListener("focus", () => root.offsetParent && refresh());

async function refresh() {
  if (!project) return;
  const mine = ++reading;
  let next: List;
  try {
    next = await invoke<List>("git_changes", { id: project.id, branch });
  } catch (e) {
    if (mine !== reading) return;
    list = { changes: [], note: String(e) };
    return draw();
  }
  if (mine !== reading) return;
  list = next;
  // Staged or unstaged since: it is in the other group now.
  const now = next.changes?.find((c) => c.path === picked?.path && c.group === picked.group);
  picked = now ?? next.changes?.find((c) => c.path === picked?.path);
  draw();
  showDiff();
}

/** Runs a git command, shows what went wrong, and reads the list again. */
async function act(command: string, args: Record<string, unknown>, then?: [string, Record<string, unknown>]) {
  if (busy || !project) return false;
  const id = project.id;
  const here = folder;
  busy = true;
  error.textContent = "";
  enable();
  let done = true;
  try {
    await invoke(command, { id, ...args });
    if (then) await invoke(then[0], { id, ...then[1] });
  } catch (e) {
    done = false;
    if (here === folder) error.textContent = String(e);
  }
  busy = false;
  enable();
  await refresh();
  return done;
}

const stagedCount = () => list?.changes?.filter((c) => c.group === "staged").length ?? 0;
const fileCount = () => new Set(list?.changes?.map((c) => c.path)).size;

function enable() {
  for (const b of [...syncButtons, ...Object.values(hunkButtons), ...files.querySelectorAll<HTMLButtonElement>(".do")]) b.disabled = busy;
  const staged = stagedCount();
  const all = fileCount();
  commitButton.textContent = staged ? `Commit ${staged} staged` : all ? `Commit all ${all}…` : "Commit";
  commitButton.disabled = busy || !all || !message.value.trim();
}

function draw() {
  const note = list?.note;
  sync.hidden = diff.hidden = !list || !!note;
  form.hidden = !list || !!note || branch;
  compare.hidden = note === "Not a git repository.";
  about.textContent = branch && list?.base ? `Everything on this branch since it left ${list.base}. Read only.` : "";
  about.hidden = !about.textContent;
  // The branch point's list says nothing about the upstream.
  distance.textContent = branch ? "" : !list?.upstream ? "No upstream" : list.ahead || list.behind ? `↑${list.ahead} ↓${list.behind}` : "Up to date";
  distance.title = list?.upstream ? `${list.ahead} to push, ${list.behind} to pull` : "";
  const push = syncButtons[2];
  push.textContent = list?.publish ? `Push to ${list.publish}` : "Push";
  push.title = list?.publish ? `Pushes this branch and sets its upstream: git push -u ${list.publish} HEAD` : "";
  const next = !list ? "Loading…" : JSON.stringify([note, list.changes, picked]);
  if (next !== drawn) {
    drawn = next;
    const focused = (document.activeElement as HTMLElement | null)?.dataset.key;
    const scroll = files.scrollTop;
    files.replaceChildren();
    if (!list) files.append(element("p", "Loading…", "empty"));
    else if (note) files.append(element("p", note, "empty"));
    else if (!list.changes.length) files.append(element("p", branch ? `Nothing differs from ${list.base}.` : "No changes. Everything is committed.", "empty"));
    else if (branch) group("Branch changes", "branch");
    else {
      group("Staged", "staged", "Unstage all");
      group("Changes", "unstaged", "Stage all");
      group("Untracked", "untracked", "Stage all");
    }
    files.scrollTop = scroll;
    if (focused) files.querySelector<HTMLElement>(`[data-key="${CSS.escape(focused)}"]`)?.focus();
  }
  enable();
}

/** Conflicts are staged one by one: that says they are solved. */
function stage(cs: Change[], on: boolean) {
  const paths = cs.flatMap((c) => (!on && c.old ? [c.path, c.old] : [c.path]));
  return act("git_stage", { paths, on });
}

async function discard(c: Change) {
  const p = project;
  const untracked = c.group === "untracked";
  const yes = await confirm(
    untracked ? `Move “${c.path}” to the Recycle Bin?` : `Discard the changes in “${c.path}”?`,
    untracked
      ? "Git does not track it. You can take it back from the Recycle Bin."
      : "The file goes back to what is staged, or else to the last commit. The changes can't be brought back.",
    untracked ? "Move to Recycle Bin" : "Discard",
  );
  if (yes && p === project) await act("git_discard", { path: c.path, untracked });
}

function group(title: string, id: Group, bulk?: string) {
  const items = list!.changes.filter((c) => c.group === id).sort((a, b) => a.path.localeCompare(b.path));
  if (!items.length) return;
  const head = element("div", "", "group");
  head.append(element("h3", title), element("small", String(items.length)), element("span", "", "space"));
  if (bulk) {
    const all = button(bulk, () => stage(items.filter((c) => c.letter !== "!"), id !== "staged"), "do link");
    all.dataset.key = `all-${id}`;
    head.append(all);
  }
  const rows = element("ul");
  for (const c of items) {
    const key = `${c.group}:${c.path}`;
    const row = element("li");
    const pick = button("", () => ((picked = c), draw(), showDiff()), "pick");
    pick.dataset.key = key;
    pick.title = c.old ? `${c.old} → ${c.path}` : c.path;
    pick.setAttribute("aria-label", `${pick.title}, ${c.letter === "!" ? "conflict" : c.letter}`);
    if (c.group === picked?.group && c.path === picked.path) pick.setAttribute("aria-current", "true");
    const cut = c.path.replace(/\/$/, "").lastIndexOf("/");
    pick.append(element("b", c.letter, `letter l${c.letter === "!" ? "D" : c.letter}`), element("span", c.path.slice(cut + 1)), element("small", c.path.slice(0, Math.max(cut, 0))));
    pick.onkeydown = (e) => {
      if (e.key === " " && c.group !== "branch") {
        e.preventDefault();
        stage([c], c.group !== "staged");
      }
    };
    pick.onkeyup = (e) => e.key === " " && e.preventDefault(); // or it would also click
    row.append(pick);
    if (c.binary) row.append(element("small", "binary"));
    if (c.added) row.append(element("small", `+${c.added}`, "added"));
    if (c.removed) row.append(element("small", `−${c.removed}`, "removed"));
    const small = (shape: IconName, label: string, action: () => unknown) => {
      const b = button("", action, "do");
      b.append(icon(shape));
      b.title = label;
      b.setAttribute("aria-label", `${label} ${c.path}`);
      b.dataset.key = `${label}:${key}`;
      row.append(b);
    };
    if (c.group === "staged") small("minus", "Unstage", () => stage([c], false));
    else if (c.group !== "branch") {
      // Only a changed or deleted file can be put back.
      if (c.group === "untracked") small("trash", "Move to the Recycle Bin…", () => discard(c));
      else if ("MDT".includes(c.letter)) small("undo", "Discard…", () => discard(c));
      small("plus", "Stage", () => stage([c], true));
    }
    rows.append(row);
  }
  files.append(head, rows);
}

files.onkeydown = (e) => {
  const step = e.key === "ArrowDown" ? 1 : e.key === "ArrowUp" ? -1 : 0;
  if (!step) return;
  e.preventDefault();
  const all = [...files.querySelectorAll<HTMLElement>(".pick")];
  const i = all.indexOf((e.target as Element).closest("li")?.querySelector(".pick") as HTMLElement);
  all[Math.min(Math.max(i + step, 0), all.length - 1)]?.focus();
};

async function showDiff() {
  const c = picked;
  const mine = ++comparing;
  name.textContent = c?.path ?? "";
  which.textContent = c ? sides[c.group] : "";
  bar.hidden = !c;
  openButton.disabled = c?.letter === "D";
  let got: Diff = { notice: list?.changes?.length ? "Pick a file to see what changed." : "" };
  if (c) got = await invoke<Diff>("git_diff", { id: project!.id, group: c.group, path: c.path, old: c.old }).catch((e) => ({ notice: String(e) }));
  const language = c && got.notice === undefined ? await LanguageDescription.matchFilename(languages, c.path.split("/").pop()!)?.load().catch(() => undefined) : undefined;
  if (mine !== comparing) return;
  found = got;
  notice.textContent = got.notice ?? (got.old === got.new ? "The text is the same: only its mode, name or line endings differ." : "");
  notice.hidden = !notice.textContent;
  const wanted = got.notice === undefined ? JSON.stringify([folder, c?.path, c?.group, inline, got]) : "";
  if (wanted === shownDiff) return mark();
  const same = view?.path === c?.path;
  const scroll = same ? view!.scroller.scrollTop : 0;
  if (!same) change = 0;
  view?.destroy();
  view = undefined;
  shownDiff = wanted;
  if (!wanted || !c) return mark();
  const extensions = (label: string) => [
    lineNumbers(),
    EditorState.readOnly.of(true),
    EditorView.editable.of(false),
    EditorView.contentAttributes.of({ "aria-label": label, tabindex: "0" }),
    EditorView.theme({}, { dark: matchMedia("(prefers-color-scheme: dark)").matches }),
    syntaxHighlighting(classHighlighter),
    language ?? [],
    // A click in the diff picks the change it is in.
    EditorView.updateListener.of((u) => {
      if (!u.selectionSet || !view || u.view !== view.b) return;
      const head = u.state.selection.main.head;
      const i = chunks().findIndex((k) => head >= k.fromB && head <= k.endB);
      if (i >= 0) (change = i), mark();
    }),
  ];
  const collapseUnchanged = { margin: 3, minSize: 4 };
  if (inline) {
    const b = new EditorView({
      parent: editor,
      doc: got.new,
      extensions: [extensions(`Changes in ${c.path}`), unifiedMergeView({ original: got.old!, mergeControls: false, collapseUnchanged })],
    });
    view = { b, path: c.path, scroller: b.scrollDOM, destroy: () => b.destroy() };
  } else {
    const both = new MergeView({
      parent: editor,
      a: { doc: got.old, extensions: extensions(`Before: ${c.path}`) },
      b: { doc: got.new, extensions: extensions(`After: ${c.path}`) },
      collapseUnchanged,
    });
    view = { b: both.b, path: c.path, scroller: both.dom, destroy: () => both.destroy() };
  }
  view.scroller.scrollTop = scroll;
  mark();
}

const chunks = () => (view && getChunks(view.b.state)?.chunks) || [];

/** Says which change the diff is on, and offers what can be done with its hunk. */
function mark() {
  const all = chunks();
  change = Math.max(0, Math.min(change, all.length - 1));
  at.textContent = all.length ? `Change ${change + 1} of ${all.length}` : "";
  previous.disabled = next.disabled = !all.length;
  sideButton.setAttribute("aria-pressed", String(!inline));
  inlineButton.setAttribute("aria-pressed", String(inline));
  const c = picked;
  hunkAt = -1;
  if (all.length && c?.letter === "M" && !c.old) {
    const doc = view!.b.state.doc;
    const line = doc.lineAt(Math.min(all[change].fromB, doc.length)).number;
    hunkAt = found.hunks?.findIndex(([start, count]) => line >= start && line <= start + Math.max(count, 1)) ?? -1;
  }
  hunkButtons.stage.hidden = hunkButtons.revert.hidden = hunkAt < 0 || c?.group !== "unstaged";
  hunkButtons.unstage.hidden = hunkAt < 0 || c?.group !== "staged";
}

function step(by: number) {
  const all = chunks();
  if (!all.length) return;
  change = (change + by + all.length) % all.length;
  const b = view!.b;
  const pos = Math.min(all[change].fromB, b.state.doc.length);
  b.dispatch({ selection: { anchor: pos }, effects: EditorView.scrollIntoView(pos, { y: "center" }) });
  mark();
}

function setInline(on: boolean) {
  inline = on;
  showDiff();
}

async function hunk(revert: boolean) {
  const c = picked;
  const here = folder;
  if (!c || hunkAt < 0) return;
  const args = { group: c.group, path: c.path, index: hunkAt, revert, old: found.old, new: found.new };
  if (revert && !(await confirm(`Revert this change in “${c.path}”?`, "The lines go back to what is staged. The change is lost.", "Revert"))) return;
  if (here === folder) await act("git_hunk", args);
}

root.onkeydown = (e) => {
  if (e.key !== "F7") return;
  e.preventDefault();
  step(e.shiftKey ? -1 : 1);
};

message.oninput = () => {
  if (project) messages.set(project.id, message.value);
  enable();
};
message.onkeydown = (e) => {
  if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) {
    e.preventDefault();
    form.requestSubmit();
  }
};
form.onsubmit = async (e) => {
  e.preventDefault();
  if (commitButton.disabled) return;
  const id = project!.id;
  const here = folder;
  const sent = message.value;
  const commit = { message: sent.trim() };
  if (stagedCount()) {
    if (!(await act("git_commit", commit))) return;
  } else {
    const rest = list!.changes;
    if (rest.some((c) => c.letter === "!")) return void (error.textContent = "Solve the conflicts and stage those files first.");
    const n = fileCount();
    const yes = await confirm(`Commit all ${n} changed ${n === 1 ? "file" : "files"}?`, "Nothing is staged, so every change and every new file is staged first.", "Commit All");
    if (!yes || here !== folder) return;
    if (!(await act("git_stage", { paths: rest.map((c) => c.path), on: true }, ["git_commit", commit]))) return;
  }
  // Only what was committed goes: more may have been typed meanwhile.
  if (messages.get(id) === sent) messages.delete(id);
  if (project?.id === id && message.value === sent) message.value = "";
  enable();
};
