/** The left side of the Code tab: the file tree and the search across files. And Quick Open. */
import { remote } from "./remote";
import { invoke } from "@tauri-apps/api/core";
import { hiddenFolders, maxBytes } from "./code-editor";
import { askText, popup } from "./code-ui";
import type { Project } from "./model";
import { type IconName, icon } from "./icons";
import { button, confirm, count, element, fail, iconButton, run } from "./ui";

interface Entry { name: string; dir: boolean }
/** A file's icon and its colour by type, as the Mac app's FileIcon.swift has them. */
export function fileIcon(name: string): SVGSVGElement {
  const lower = name.toLowerCase(), ext = lower.includes(".") ? lower.slice(lower.lastIndexOf(".") + 1) : "";
  const look = byExtension.find(([exts]) => exts.split(" ").includes(ext));
  const [shape, color] = look ? [look[1], look[2]]
    : lower.startsWith(".git") ? ["branch" as const, "secondary"]
    : lower.startsWith(".env") ? ["gear" as const, "purple"]
    : ["doc" as const, "secondary"];
  const svg = icon(shape, "file");
  svg.style.color = `var(--${color})`;
  return svg;
}
const byExtension: [string, IconName, string][] = [
  ["ts tsx mts cts", "code", "blue"], ["js jsx mjs cjs", "code", "yellow"], ["swift py rb go rs java kt c h cpp cs php", "code", "teal"],
  ["html xml vue svelte", "code", "orange"], ["css scss less", "hash", "blue"], ["json jsonc", "braces", "yellow"],
  ["yml yaml toml ini env plist conf", "gear", "purple"], ["md mdx txt rst", "lines", "blue"], ["png jpg jpeg gif webp svg ico heic", "image", "green"],
  ["sh zsh bash fish ps1 cmd bat", "terminal", "green"], ["sql db sqlite", "stack", "purple"], ["lock resolved", "lock", "secondary"],
];

/** Changed files by path, as git has it: M, A, U or D. */
export type Marks = Map<string, string>;

const parentOf = (path: string) => path.slice(0, Math.max(0, path.lastIndexOf("/")));
const join = (dir: string, name: string) => (dir ? `${dir}/${name}` : name);
/** As File Explorer and a terminal write it. */
const absolute = (p: Project, path: string) => {
  const folder = p.worktree ?? p.path;
  const sep = folder.includes("\\") ? "\\" : "/";
  return path ? `${folder.replace(/[\\/]+$/, "")}${sep}${path.split("/").join(sep)}` : folder;
};

// MARK: files

interface Folders { expanded: Set<string>; listings: Map<string, Entry[]>; selected: string; error?: string }

export class Tree {
  host = element("div", "", "code-panel");
  private title = element("strong");
  private rows = element("div", "", "code-list");
  private all = new Map<string, Folders>();
  private project!: Project;
  private drawn = "";
  marks: Marks = new Map();

  private tabs: {
    open(path: string, keep: boolean): void;
    active(): string | undefined;
    renamed(from: string, to: string): void;
    deleted(path: string): void;
    unsaved(path: string): number;
  };

  constructor(tabs: Tree["tabs"]) {
    this.tabs = tabs;
    const head = element("div", "", "code-head");
    head.append(
      this.title,
      element("span", "", "space"),
      iconButton("newfile", "New file…", () => this.create(false)),
      iconButton("newfolder", "New folder…", () => this.create(true)),
      iconButton("collapse", "Collapse all folders", () => (this.folders.expanded.clear(), this.draw())),
    );
    this.rows.setAttribute("role", "tree");
    this.rows.setAttribute("aria-label", "Files");
    this.rows.onkeydown = (e) => this.key(e);
    this.host.append(head, this.rows);
  }

  private get folders() {
    let f = this.all.get(this.project.id);
    if (!f) this.all.set(this.project.id, (f = { expanded: new Set(), listings: new Map(), selected: "" }));
    return f;
  }

  show(p: Project) {
    const other = this.project?.id !== p.id;
    this.project = p;
    this.title.textContent = p.name;
    this.title.title = p.worktree ?? p.path;
    if (!other) return;
    this.draw();
    void this.refresh();
  }

  reload() {
    if (this.project) void this.refresh();
  }

  /** Lists the root and the open folders again; draws only what changed. */
  async refresh() {
    const p = this.project, folders = this.folders;
    for (const dir of ["", ...folders.expanded]) {
      try {
        folders.listings.set(dir, await invoke<Entry[]>("code_list", { project: p.id, dir, hidden: hiddenFolders() }));
        if (!dir) folders.error = undefined;
      } catch (error) {
        folders.listings.delete(dir);
        if (dir) folders.expanded.delete(dir);
        else folders.error = String(error);
      }
    }
    if (this.project === p) this.draw();
  }

  /** Unfolds the folders above a file and selects it. */
  reveal(path: string) {
    if (!this.project) return;
    const folders = this.folders;
    for (let dir = parentOf(path); dir; dir = parentOf(dir)) folders.expanded.add(dir);
    folders.selected = path;
    void this.refresh();
  }

  private entries(dir = "", depth = 0): [string, Entry, number][] {
    return (this.folders.listings.get(dir) ?? []).flatMap((e): [string, Entry, number][] => {
      const path = join(dir, e.name);
      return [[path, e, depth], ...(e.dir && this.folders.expanded.has(path) ? this.entries(path, depth + 1) : [])];
    });
  }

  redraw() {
    if (this.project) this.draw();
  }

  private draw() {
    const folders = this.folders;
    const entries = this.entries();
    const note = folders.error ?? (!folders.listings.has("") ? "Loading…" : entries.length ? "" : "This folder is empty.");
    const now = JSON.stringify([this.project.id, note, folders.selected, entries, [...folders.expanded], [...this.marks]]);
    if (now === this.drawn) return;
    this.drawn = now;
    const focused = this.rows.contains(document.activeElement);
    const scroll = this.rows.scrollTop;
    const selected = entries.some(([path]) => path === folders.selected) ? folders.selected : entries[0]?.[0];
    this.rows.replaceChildren(
      ...(note ? [element("p", note, folders.error ? "code-note code-error" : "code-note")] : []),
      ...entries.map(([path, e, depth]) => {
        const open = folders.expanded.has(path);
        const row = button("", () => {}, "code-row");
        const fold = element("span", "", "code-fold");
        if (e.dir) fold.append(icon(open ? "down" : "right"));
        const kind = e.dir ? icon("folder", open ? "file" : "file solid") : fileIcon(e.name);
        row.append(...Array.from({ length: depth }, () => element("span", "", "code-guide")), fold, kind, element("span", e.name, "name"));
        // The second click of a double click keeps the tab.
        row.onclick = (event) => this.pick(path, e.dir, event.detail > 1);
        const mark = e.dir ? undefined : this.marks.get(path);
        if (mark) {
          row.classList.add(`code-mark-${mark}`);
          row.append(element("small", mark));
          row.setAttribute("aria-label", `${e.name}, ${{ M: "modified", A: "added", U: "untracked", D: "deleted" }[mark]}`);
        } else if (e.dir && [...this.marks.keys()].some((f) => f.startsWith(`${path}/`))) row.classList.add("code-mark-M");
        row.dataset.path = path;
        row.title = path;
        row.tabIndex = path === selected ? 0 : -1;
        row.setAttribute("role", "treeitem");
        row.setAttribute("aria-level", String(depth + 1));
        row.setAttribute("aria-selected", String(path === folders.selected));
        if (e.dir) row.setAttribute("aria-expanded", String(open));
        row.oncontextmenu = (event) => (this.select(path), this.menu(event, path));
        return row;
      }),
    );
    this.rows.scrollTop = scroll;
    if (focused) this.row(selected)?.focus();
  }

  private row(path?: string) {
    return path ? this.rows.querySelector<HTMLElement>(`[data-path="${CSS.escape(path)}"]`) : null;
  }

  private select(path: string) {
    this.folders.selected = path;
    this.draw();
    this.row(path)?.focus();
  }

  private pick(path: string, dir: boolean, keep = false) {
    this.folders.selected = path;
    if (!dir) return this.draw(), this.tabs.open(path, keep);
    if (!this.folders.expanded.delete(path)) this.folders.expanded.add(path);
    this.draw();
    this.row(path)?.focus();
    void this.refresh();
  }

  private key(e: KeyboardEvent) {
    const path = (e.target as HTMLElement).dataset.path;
    if (!path || e.ctrlKey || e.altKey) return;
    const entries = this.entries();
    const i = entries.findIndex(([p]) => p === path);
    const dir = entries[i]?.[1].dir;
    const open = this.folders.expanded.has(path);
    if (e.key === "ArrowDown") this.select(entries[Math.min(i + 1, entries.length - 1)][0]);
    else if (e.key === "ArrowUp") this.select(entries[Math.max(i - 1, 0)][0]);
    else if (e.key === "ArrowRight" && dir && !open) this.pick(path, true);
    else if (e.key === "ArrowLeft" && dir && open) this.pick(path, true);
    else if (e.key === "ArrowLeft" && parentOf(path)) this.select(parentOf(path));
    else if (e.key === "F2") this.rename(path);
    else if (e.key === "Delete") void this.remove(path);
    else return;
    e.preventDefault();
  }

  /** What a file's row and its tab have in common. */
  fileItems(path: string): [string, () => unknown][] {
    const copy = (text: string) => navigator.clipboard.writeText(text).catch(fail);
    return [
      ...(remote ? [] : [["Open in default app", () => run("code_open", { project: this.project.id, path })] as [string, () => unknown]]),
      ["Reveal in File Explorer", () => run("reveal", { path: absolute(this.project, path) })],
      ["Copy path", () => copy(absolute(this.project, path))],
      ["Copy relative path", () => copy(path)],
      ["Rename…", () => this.rename(path)],
      ["Delete…", () => this.remove(path)],
    ];
  }

  private menu(event: MouseEvent, path: string) {
    popup(event, [
      ["New file…", () => this.create(false, path)],
      ["New folder…", () => this.create(true, path)],
      ...(path ? [null, ...this.fileItems(path)] : []),
    ]);
  }

  private create(folder: boolean, at = this.folders.selected) {
    const p = this.project;
    const isDir = this.entries().some(([path, e]) => path === at && e.dir);
    const start = isDir ? at : parentOf(at);
    askText(folder ? "New folder" : "New file", `Where in ${p.name}? Folders that don't exist yet are created too.`, "Create", start ? `${start}/` : "", 0, async (typed) => {
      const path = typed.replace(/\\/g, "/");
      if (path.split("/").some((part) => ["", ".", ".."].includes(part))) throw "Type a name, such as notes.md or docs/notes.md.";
      await invoke("code_create", { project: p.id, path, folder });
      if (this.project.id !== p.id) return;
      this.reveal(path);
      if (!folder) this.tabs.open(path, true);
    });
  }

  private rename(path: string) {
    const p = this.project;
    const name = path.slice(path.lastIndexOf("/") + 1);
    const dot = name.lastIndexOf(".");
    askText(`Rename “${name}”`, "", "Rename", name, dot > 0 ? dot : name.length, async (typed) => {
      if (typed === name) return;
      const to = await invoke<string>("code_rename", { project: p.id, path, name: typed });
      if (this.project.id !== p.id) return;
      const folders = this.folders;
      const moved = (f: string) => (f === path || f.startsWith(`${path}/`) ? to + f.slice(path.length) : f);
      folders.expanded = new Set([...folders.expanded].map(moved));
      folders.selected = moved(folders.selected);
      this.tabs.renamed(path, to);
      void this.refresh();
    });
  }

  private async remove(path: string) {
    const p = this.project;
    const n = this.tabs.unsaved(path);
    const name = path.slice(path.lastIndexOf("/") + 1);
    const text = `You can put it back from the Recycle Bin.${n ? ` Unsaved changes in ${count(n, "file")} are lost.` : ""}`;
    if (!(await confirm(`Move “${name}” to the Recycle Bin?`, text, "Delete"))) return;
    if ((await run("code_delete", { project: p.id, path })) === undefined || this.project.id !== p.id) return;
    this.tabs.deleted(path);
    await this.refresh();
  }
}

// MARK: search

interface Hit { path: string; line: number; column: number; length: number; text: string; marks: [number, number][] }
interface Found { query: string; case: boolean; word: boolean; regex: boolean; hits: Hit[]; capped: boolean; running: boolean; error?: string }

export class Search {
  host = element("div", "", "code-panel");
  private input = element("input");
  private case = element("input");
  private word = element("input");
  private regex = element("input");
  private summary = element("p", "", "code-note");
  private results = element("div", "", "code-list");
  private all = new Map<string, Found>();
  private project?: Project;
  private timer?: number;
  private latest = 0;
  private open: (path: string, line: number, column: number, length: number, keep: boolean) => void;

  constructor(open: Search["open"]) {
    this.open = open;
    this.input.type = "search";
    this.input.placeholder = "Find in files";
    this.input.setAttribute("aria-label", "Find in files");
    this.input.spellcheck = false;
    this.input.oninput = () => this.start(250);
    this.input.onkeydown = (e) => {
      if (e.key === "Enter") this.start(0);
      else if (e.key === "ArrowDown") (e.preventDefault(), this.results.querySelector("button")?.focus());
    };
    const options = element("div", "", "code-options");
    for (const [box, text] of [[this.case, "Match case"], [this.word, "Whole word"], [this.regex, "Regex"]] as const) {
      box.type = "checkbox";
      box.onchange = () => this.start(0);
      const label = element("label");
      label.append(box, text);
      options.append(label);
    }
    this.results.onkeydown = (e) => {
      const rows = [...this.results.querySelectorAll("button")];
      const i = rows.indexOf(document.activeElement as HTMLButtonElement);
      const to = e.key === "ArrowDown" ? rows[i + 1] : e.key === "ArrowUp" ? (rows[i - 1] ?? this.input) : undefined;
      if (to) (e.preventDefault(), to.focus());
    };
    this.summary.setAttribute("role", "status");
    this.host.append(this.input, options, this.summary, this.results);
  }

  private get found() {
    let f = this.all.get(this.project!.id);
    if (!f) this.all.set(this.project!.id, (f = { query: "", case: false, word: false, regex: false, hits: [], capped: false, running: false }));
    return f;
  }

  show(p: Project) {
    if (this.project?.id === p.id) return;
    clearTimeout(this.timer);
    this.project = p;
    const f = this.found;
    this.input.value = f.query;
    this.case.checked = f.case;
    this.word.checked = f.word;
    this.regex.checked = f.regex;
    if (f.running) this.start(0);
    else this.draw();
  }

  focus() {
    this.input.focus();
    this.input.select();
  }

  private start(wait: number) {
    clearTimeout(this.timer);
    const p = this.project!, f = this.found;
    Object.assign(f, { query: this.input.value, case: this.case.checked, word: this.word.checked, regex: this.regex.checked, error: undefined, running: !!this.input.value });
    if (!f.query) Object.assign(f, { hits: [], capped: false });
    this.draw();
    const mine = ++this.latest;
    if (!f.query) return;
    this.timer = setTimeout(async () => {
      try {
        const got = await invoke<{ hits: Hit[]; capped: boolean }>("code_search", {
          project: p.id, query: f.query, case: f.case, word: f.word, regex: f.regex, hidden: hiddenFolders(), max: maxBytes(),
        });
        if (mine !== this.latest) return;
        Object.assign(f, got, { running: false });
      } catch (error) {
        if (mine !== this.latest) return;
        Object.assign(f, { hits: [], capped: false, running: false, error: String(error) });
      }
      if (this.project?.id === p.id) this.draw();
    }, wait);
  }

  private draw() {
    const f = this.found;
    const files = new Map<string, Hit[]>();
    for (const hit of f.hits) files.set(hit.path, [...(files.get(hit.path) ?? []), hit]);
    this.summary.classList.toggle("code-error", !!f.error);
    this.summary.textContent =
      f.error ??
      (f.running ? "Searching…"
      : !f.query ? ""
      : !f.hits.length ? "No results"
      : f.capped ? `The first ${f.hits.length} lines in ${count(files.size, "file")}. More exist: narrow the search.`
      : `${count(f.hits.length, "result")} in ${count(files.size, "file")}`);
    this.results.replaceChildren(
      ...[...files].flatMap(([path, hits]) => [
        element("h4", `${path} (${hits.length})`),
        ...hits.map((hit) => {
          const row = button("", () => {}, "code-row code-hit");
          row.onclick = (e) => this.open(hit.path, hit.line, hit.column, hit.length, e.detail > 1);
          let at = 0;
          row.append(element("small", String(hit.line)));
          for (const [from, to] of hit.marks) {
            row.append(hit.text.slice(at, from), element("mark", hit.text.slice(from, to)));
            at = to;
          }
          row.append(hit.text.slice(at));
          return row;
        }),
      ]),
    );
  }
}

// MARK: quick open

/** Case-insensitive subsequence match. */
function matches(query: string, text: string) {
  let i = 0;
  for (const c of text.toLowerCase()) if (c === query[i]) i++;
  return i === query.length;
}

/** File-name matches before folder-only ones, then recent files, then shorter paths. */
function rank(query: string, paths: string[], recent: string[]) {
  const q = query.toLowerCase().replace(/\\/g, "/");
  const at = (p: string) => (recent.indexOf(p) + 1 || recent.length + 1);
  return paths
    .flatMap((p): [number, string][] => (matches(q, p.slice(p.lastIndexOf("/") + 1)) ? [[0, p]] : matches(q, p) ? [[1, p]] : []))
    .sort(([a, p], [b, r]) => (q ? a - b : 0) || at(p) - at(r) || p.length - r.length || p.localeCompare(r))
    .slice(0, 50)
    .map(([, p]) => p);
}

export class QuickOpen {
  private open: (path: string) => void;
  private recent: () => string[];

  constructor(open: QuickOpen["open"], recent: QuickOpen["recent"]) {
    this.open = open;
    this.recent = recent;
  }

  show(p: Project) {
    if (document.querySelector(".code-quick")) return;
    const d = element("dialog", "", "code-dialog code-quick");
    d.setAttribute("aria-label", "Go to file");
    const input = element("input");
    input.placeholder = "Go to File…";
    input.setAttribute("aria-label", "Go to file");
    input.spellcheck = false;
    const list = element("div", "", "code-list");
    const note = element("p", "Loading…", "code-note");
    d.append(input, note, list);
    d.addEventListener("close", () => d.remove());
    d.onclick = (e) => e.target === d && d.close();
    let all: string[] | undefined, results: string[] = [], picked = 0, capped = false;
    const choose = (path: string) => (d.close(), this.open(path));
    const draw = () => {
      if (!all) return;
      note.textContent = !results.length ? "No files match." : capped ? "Only the first 20,000 files are searched." : "";
      list.replaceChildren(
        ...results.map((path, i) => {
          const row = button(path.slice(path.lastIndexOf("/") + 1), () => choose(path), "code-row");
          row.prepend(fileIcon(path.slice(path.lastIndexOf("/") + 1)));
          row.append(element("small", parentOf(path)));
          row.setAttribute("aria-selected", String(i === picked));
          return row;
        }),
      );
      list.children[picked]?.scrollIntoView({ block: "nearest" });
    };
    const filter = () => {
      results = rank(input.value, all ?? [], this.recent());
      picked = 0;
      draw();
    };
    input.oninput = filter;
    input.onkeydown = (e) => {
      if (e.key === "Enter" && results[picked]) choose(results[picked]);
      else if (e.key === "ArrowDown") picked = Math.min(picked + 1, results.length - 1);
      else if (e.key === "ArrowUp") picked = Math.max(picked - 1, 0);
      else return;
      e.preventDefault();
      draw();
    };
    document.body.append(d);
    d.showModal();
    input.focus();
    invoke<{ files: string[]; capped: boolean }>("code_files", { project: p.id, hidden: hiddenFolders() }).then(
      (got) => ((all = got.files), (capped = got.capped), filter()),
      (error) => (note.textContent = String(error)),
    );
  }
}
