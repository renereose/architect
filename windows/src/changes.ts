import { invoke } from "@tauri-apps/api/core";
import { LanguageDescription, syntaxHighlighting } from "@codemirror/language";
import { languages } from "@codemirror/language-data";
import { unifiedMergeView } from "@codemirror/merge";
import { EditorState } from "@codemirror/state";
import { EditorView, lineNumbers } from "@codemirror/view";
import { classHighlighter } from "@lezer/highlight";
import "./changes.css";
import { type View, app } from "./app";
import type { Project } from "./model";
import { button, confirm, element } from "./ui";

type Group = "staged" | "unstaged" | "untracked";
interface Change { group: Group; path: string; letter: string; old?: string | null }
interface List { note?: string; changes: Change[]; upstream: boolean; ahead: number; behind: number }
interface Diff { old?: string; new?: string; notice?: string }

const sides: Record<Group, string> = {
  staged: "last commit → staged",
  unstaged: "staged → your file",
  untracked: "new file",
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
bar.append(name, which, element("span", "", "space"), openButton);
const notice = element("p", "", "notice");
const editor = element("div", "", "editor");
diff.append(bar, notice, editor);

let project: Project | undefined;
let folder = "";
let list: List | undefined;
let picked: Change | undefined;
let view: EditorView | undefined;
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
side.append(sync, error, files, form);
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
    next = await invoke<List>("git_changes", { id: project.id });
  } catch (e) {
    if (mine !== reading) return;
    list = { changes: [], upstream: false, ahead: 0, behind: 0, note: String(e) };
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
async function act(command: string, args: Record<string, unknown>) {
  if (busy || !project) return false;
  const id = project.id;
  const at = folder;
  busy = true;
  error.textContent = "";
  enable();
  let done = true;
  try {
    await invoke(command, { id, ...args });
  } catch (e) {
    done = false;
    if (at === folder) error.textContent = String(e);
  }
  busy = false;
  enable();
  await refresh();
  return done;
}

function enable() {
  for (const b of [...syncButtons, ...files.querySelectorAll<HTMLButtonElement>(".do")]) b.disabled = busy;
  const staged = list?.changes?.filter((c) => c.group === "staged").length ?? 0;
  commitButton.textContent = staged ? `Commit ${staged} staged` : "Commit";
  commitButton.disabled = busy || !staged || !message.value.trim();
}

function draw() {
  const note = list?.note;
  sync.hidden = form.hidden = diff.hidden = !list || !!note;
  distance.textContent = !list?.upstream ? "No upstream" : list.ahead || list.behind ? `↑${list.ahead} ↓${list.behind}` : "Up to date";
  distance.title = list?.upstream ? `${list.ahead} to push, ${list.behind} to pull` : "This branch has no upstream branch";
  const next = !list ? "Loading…" : JSON.stringify([note, list.changes, picked]);
  if (next !== drawn) {
    drawn = next;
    const focused = (document.activeElement as HTMLElement | null)?.dataset.key;
    const scroll = files.scrollTop;
    files.replaceChildren();
    if (!list) files.append(element("p", "Loading…", "empty"));
    else if (note) files.append(element("p", note, "empty"));
    else if (!list.changes.length) files.append(element("p", "No changes. Everything is committed.", "empty"));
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

function group(title: string, id: Group, bulk: string) {
  const items = list!.changes.filter((c) => c.group === id).sort((a, b) => a.path.localeCompare(b.path));
  if (!items.length) return;
  const head = element("div", "", "group");
  const all = button(bulk, () => stage(items.filter((c) => c.letter !== "!"), id !== "staged"), "do link");
  all.dataset.key = `all-${id}`;
  head.append(element("h3", title), element("small", String(items.length)), element("span", "", "space"), all);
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
      if (e.key === " ") {
        e.preventDefault();
        stage([c], c.group !== "staged");
      }
    };
    pick.onkeyup = (e) => e.key === " " && e.preventDefault(); // or it would also click
    row.append(pick);
    const small = (icon: string, label: string, action: () => unknown) => {
      const b = button(icon, action, "do");
      b.title = label;
      b.setAttribute("aria-label", `${label} ${c.path}`);
      b.dataset.key = `${label}:${key}`;
      row.append(b);
    };
    if (c.group === "staged") small("−", "Unstage", () => stage([c], false));
    else {
      // Only a changed or deleted file can be put back.
      if (c.group === "untracked") small("✕", "Move to the Recycle Bin…", () => discard(c));
      else if ("MDT".includes(c.letter)) small("↶", "Discard…", () => discard(c));
      small("+", "Stage", () => stage([c], true));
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
  let found: Diff = { notice: list?.changes?.length ? "Pick a file to see what changed." : "" };
  if (c) found = await invoke<Diff>("git_diff", { id: project!.id, group: c.group, path: c.path, old: c.old }).catch((e) => ({ notice: String(e) }));
  if (mine !== comparing) return;
  notice.textContent = found.notice ?? (found.old === found.new ? "The text is the same: only its mode, name or line endings differ." : "");
  notice.hidden = !notice.textContent;
  const language = c && found.notice === undefined ? await LanguageDescription.matchFilename(languages, c.path.split("/").pop()!)?.load().catch(() => undefined) : undefined;
  if (mine !== comparing) return;
  const next = found.notice === undefined ? JSON.stringify([folder, c?.path, c?.group, found]) : "";
  if (next === shownDiff) return;
  const scroll = view && view.dom.dataset.path === c?.path ? view.scrollDOM.scrollTop : 0;
  view?.destroy();
  view = undefined;
  shownDiff = next;
  if (!next || !c) return;
  view = new EditorView({
    parent: editor,
    doc: found.new,
    extensions: [
      lineNumbers(),
      EditorState.readOnly.of(true),
      EditorView.contentAttributes.of({ "aria-label": `Changes in ${c.path}`, tabindex: "0" }),
      EditorView.editable.of(false),
      EditorView.theme({}, { dark: matchMedia("(prefers-color-scheme: dark)").matches }),
      syntaxHighlighting(classHighlighter),
      language ?? [],
      unifiedMergeView({ original: found.old!, mergeControls: false, collapseUnchanged: { margin: 3, minSize: 4 } }),
    ],
  });
  view.dom.dataset.path = c.path;
  view.scrollDOM.scrollTop = scroll;
}

message.oninput = () => {
  if (project) messages.set(project.id, message.value);
  enable();
};
message.onkeydown = (e) => {
  if (e.key === "Enter" && e.ctrlKey) {
    e.preventDefault();
    form.requestSubmit();
  }
};
form.onsubmit = async (e) => {
  e.preventDefault();
  if (commitButton.disabled) return;
  const id = project!.id;
  const sent = message.value;
  if (!(await act("git_commit", { message: sent.trim() }))) return;
  // Only what was committed goes: more may have been typed meanwhile.
  if (messages.get(id) === sent) messages.delete(id);
  if (project?.id === id && message.value === sent) message.value = "";
  enable();
};
