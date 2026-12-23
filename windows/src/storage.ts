import "./storage.css";
import { invoke } from "@tauri-apps/api/core";
import { open } from "@tauri-apps/plugin-dialog";
import { app, type View } from "./app";
import type { Project } from "./model";
import { onSettings, setSetting, setting } from "./settings";
import { popup } from "./code-ui";
import { type IconName, icon } from "./icons";
import { button, confirm, count, element, fail, iconButton, run } from "./ui";

/** One line of a scan, from storage.rs, which keeps its own list of what may be removed. */
interface Row {
  id: string;
  section: string;
  name: string;
  detail: string;
  bytes: number;
  path: string | null;
  removal: "none" | "trash" | "contents" | "worktree" | "go";
  cost: string;
  changed: number | null;
  owner: string | null;
  merged: boolean;
}
interface Drive { name: string; free: number; total: number }
/** A scan, running or done. */
interface Scan { rows?: Row[]; drives?: Drive[]; error?: string; at?: number }

const views = ["This project", "Overview", "Projects", "Worktrees", "Caches", "Build folders", "Versions", "Claude", "Docker", "Other", "App caches"] as const;
type Kind = (typeof views)[number];
const blurbs: Record<Kind, string> = {
  "This project": "What this project's folder holds, largest first.",
  "Overview": "Everything developer related on this computer.",
  "Projects": "What each project in Architect costs: build folders, git, worktrees and Claude.",
  "Worktrees": "Worktrees of your projects, and whether main already has everything in them.",
  "Caches": "Downloads and caches of developer tools. They come back when needed.",
  "Build folders": "Build output and packages in your projects and the folders around them.",
  "Versions": "Runtimes and toolchains you installed. Removing one means installing it again.",
  "Claude": "Transcripts of folders outside your projects.",
  "Docker": "Images, containers, volumes and build cache.",
  "Other": "Large folders in ~/.cache that Architect does not know.",
  "App caches": "Large caches of other apps in ~/Library/Caches.",
};
/** The scan each machine-wide view reads, and the section of its rows. */
const sources: Partial<Record<Kind, [group: string, section: string]>> = {
  "Worktrees": ["worktrees", "worktrees"], "Caches": ["caches", "caches"], "Build folders": ["build", "build"],
  "Versions": ["versions", "versions"], "Claude": ["claude", "claude"], "Docker": ["docker", "docker"],
  "Other": ["caches", "other"], "App caches": ["caches", "apps"],
};
const groups = ["caches", "build", "worktrees", "versions", "claude", "docker"];
const verbs = { trash: "Move to Recycle Bin", contents: "Empty", worktree: "Remove worktree", go: "Empty with Go", none: "" };

const scans = new Map<string, Scan>();
const expanded = new Set<string>();
let view: Kind = "This project";
let project: Project;
/** The folder of the project being looked into, with forward slashes. */
let folder = "";
let idleDays = 0;
let root: HTMLElement | undefined;

const size = (b: number) => {
  const units = ["bytes", "KB", "MB", "GB", "TB"];
  const i = Math.min(units.length - 1, Math.floor(Math.log2(Math.max(b, 1)) / 10));
  return `${(b / 1024 ** i).toFixed(i < 3 ? 0 : 1)} ${units[i]}`;
};
const sum = (rows: Row[]) => rows.reduce((a, r) => a + r.bytes, 0);
const ago = (seconds: number) => {
  const days = Math.floor((Date.now() / 1000 - seconds) / 86400);
  return days < 1 ? "today" : days === 1 ? "yesterday" : `${days} days ago`;
};
const older = (r: Row, days: number) => r.changed !== null && Date.now() / 1000 - r.changed > days * 86400;

/** Starts a scan unless it ran or runs; the answer of one that was thrown away is dropped. */
function need(key: string, command: string, args: Record<string, unknown> = {}): Scan {
  let scan = scans.get(key);
  if (scan) return scan;
  scans.set(key, (scan = {}));
  const mine = scan;
  invoke<never>(command, args)
    .then((answer) => void (command === "storage_space" ? (mine.drives = answer) : (mine.rows = answer)))
    .catch((e) => void (mine.error = String(e)))
    .finally(() => {
      mine.at = Date.now();
      if (scans.get(key) === mine) render();
    });
  return mine;
}
const group = (name: string) => need(name, "storage_group", { group: name });
const report = (p: Project) => need(`project:${p.id}`, "storage_project", { project: p.id });
const space = () => need("space", "storage_space");
const rowsOf = (kind: Kind) => {
  const source = sources[kind];
  return source ? (group(source[0]).rows ?? []).filter((r) => r.section === source[1]) : [];
};

/** What "Clean all" covers: caches that download again or rebuild, and build folders untouched for 90 days. */
const cleanable = () =>
  groups.slice(0, 2).flatMap((g) => scans.get(g)?.rows ?? []).filter((r) =>
    r.removal !== "none" && (r.cost === "Downloads again" || r.cost === "Rebuilds") && (r.section === "caches" || (r.section === "build" && older(r, 90))));

/** Takes a removed row's path out of every scan. */
function forget(row: Row) {
  for (const scan of scans.values()) scan.rows = scan.rows?.filter((r) => r.path !== row.path);
  scans.delete("space");
}

const warning = (r: Row) =>
  r.removal === "worktree" ? "Runs git worktree remove. A worktree with changes is refused. Files git ignores in it are deleted with it, not moved to the Recycle Bin."
  : r.removal === "go" ? "Runs go clean -modcache. It deletes the modules for good; they download again."
  : (r.removal === "contents" ? "Moves what is in it to the Recycle Bin; files in use stay. "
    : r.cost === "Has to be installed again" ? "Moves it to the Recycle Bin. You will have to install it again. "
    : r.section === "other" || r.section === "apps" ? "Architect does not know this folder. It moves to the Recycle Bin. "
    : (r.section === "file" || r.section === "dir") && r.detail !== "Ignored by git" ? "Git does not ignore it: it may be your own work. It moves to the Recycle Bin. "
    : "Moves it to the Recycle Bin. ") + "The space is free once the Recycle Bin is emptied.";

/** Removes the rows one after another; the ones that fail are said together and the rest still goes. */
async function removeAll(rows: Row[]) {
  const errors: string[] = [];
  for (const r of rows) {
    try {
      await invoke("storage_remove", { id: r.id });
      forget(r);
    } catch (e) {
      errors.push(`${r.name}: ${e}`);
    }
    render();
  }
  if (errors.length) await fail(`Could not remove everything:\n${errors.join("\n")}`);
}

async function removeAsked(rows: Row[], title: string, text: string, ok: string) {
  if (await confirm(title, text, ok)) await removeAll(rows);
}

/** A button that keeps the focus when the view is drawn again. */
function key<T extends HTMLElement>(e: T, name: string) {
  e.dataset.key = name;
  return e;
}

function bar(parts: [value: number, title: string][], whole: number, className = "") {
  const b = element("div", "", `bar ${className}`);
  b.setAttribute("aria-hidden", "true");
  parts.forEach(([value, title], i) => {
    const part = element("span", "", `c${i % 6}`);
    part.style.width = `${(100 * value) / Math.max(whole, 1)}%`;
    part.title = title;
    b.append(part);
  });
  return b;
}

/** One row: name, what it is, a bar against the largest, size and what can be done with it. */
function line(r: Row, largest: number) {
  const l = element("div", "", "line");
  const what = element("div", "", "what");
  if (r.section === "dir" && r.path) {
    const name = r.name;
    what.append(key(button(`${name}/`, () => { folder = folder ? `${folder}/${name}` : name; render(); }), `open:${name}`));
  } else what.append(element("span", r.name));
  what.append(element("small", [r.detail, r.cost, r.changed === null ? "" : `changed ${ago(r.changed)}`, r.merged ? "safe to remove" : ""].filter(Boolean).join(" · ")));
  l.append(what, bar([[r.bytes, ""]], largest, "row-bar"), element("span", size(r.bytes), "size"));
  const actions: [string, () => unknown][] = [];
  if (r.path) actions.push(["Reveal in File Explorer", () => run("reveal", { path: r.path })]);
  if (r.removal !== "none") {
    const verb = verbs[r.removal];
    actions.push([`${verb}…`, () => removeAsked([r], `${verb}?`, `${r.name} (${size(r.bytes)})\n\n${warning(r)}`, verb)]);
  }
  if (actions.length) {
    const more = key(iconButton("more", `Actions for ${r.name}`, (e) => popup(e, actions)), `actions:${r.path}`);
    l.append(more);
    l.oncontextmenu = (e) => popup(e, actions);
  }
  return l;
}

/** A card of rows, largest first, the first 12 until asked for all. */
function card(title: string, rows: Row[], extra: HTMLElement[] = []) {
  const c = element("section", "", "panel");
  const top = element("div", "", "top");
  top.append(element("h3", title), element("small", count(rows.length, "item")), element("span", "", "space"), ...extra, element("span", size(sum(rows)), "size"));
  c.append(top);
  const sorted = [...rows].sort((a, b) => b.bytes - a.bytes);
  const id = `${view}:${title}`;
  for (const r of expanded.has(id) ? sorted : sorted.slice(0, 12)) c.append(line(r, sorted[0].bytes));
  if (sorted.length > 12 && !expanded.has(id)) c.append(key(button(`Show all ${sorted.length}`, () => { expanded.add(id); render(); }), `all:${id}`));
  return c;
}

/** Cards of rows grouped by a key, the largest group first. */
function grouped(rows: Row[], by: (r: Row) => string) {
  const map = new Map<string, Row[]>();
  for (const r of rows) map.set(by(r), [...(map.get(by(r)) ?? []), r]);
  return [...map].sort((a, b) => sum(b[1]) - sum(a[1])).map(([title, r]) => card(title, r));
}

const note = (text: string, className = "fact") => element("p", text, className);
/** "Measuring…", the error, or nothing once the scan is there. */
const state = (scan: Scan) => (scan.error ? note(scan.error, "warn") : scan.at ? undefined : note("Measuring…"));

function cleanBuild(rows: Row[], label = "Clean build data…") {
  const build = rows.filter((r) => r.section === "build" && r.removal === "trash");
  const b = button(label, () => removeAsked(build, `Move ${count(build.length, "folder")} to the Recycle Bin?`,
    `${size(sum(build))}: build folders and packages of this project. They are made again by the next build or install. The space is free once the Recycle Bin is emptied.`, "Move to Recycle Bin"));
  b.disabled = !build.length;
  return b;
}

function thisProject(): (HTMLElement | undefined)[] {
  const summary = report(project);
  const rows = summary.rows ?? [];
  const total = element("div", "", "top hero");
  total.append(
    element("h2", summary.rows ? size(sum(rows)) : "Scanning…"),
    element("small", summary.at ? `Scanned at ${new Date(summary.at).toLocaleTimeString()}` : ""),
    element("span", "", "space"), key(cleanBuild(rows), "clean-build"), key(button("Rescan", () => { scans.clear(); render(); }), "rescan"),
  );
  const sorted = [...rows].sort((a, b) => b.bytes - a.bytes).filter((r) => r.section !== "other" || r.bytes);
  const list = element("div", "", "rows");
  list.append(...sorted.map((r) => line(r, sorted[0].bytes)));

  const listing = need(`folder:${project.id}:${folder}`, "storage_folder", { project: project.id, path: folder });
  const crumbs = element("div", "", "top");
  const parts = folder ? folder.split("/") : [];
  [project.name, ...parts].forEach((name, i) => {
    const to = parts.slice(0, i).join("/");
    const b = key(button(name, () => { folder = to; render(); }), `crumb:${i}`);
    b.disabled = i === parts.length;
    crumbs.append(b);
  });
  const explorer = element("section", "", "panel");
  const entries = listing.rows ?? [];
  explorer.append(crumbs, state(listing) ?? "", ...entries.slice(0, 200).map((r) => line(r, entries[0].bytes)));
  if (listing.rows && !entries.length) explorer.append(note("This folder is empty."));
  if (entries.length > 200) explorer.append(note(`The 200 largest of ${entries.length} are shown.`));
  return [total, state(summary), list, explorer];
}

const kinds: [name: string, section: string][] = [["Build folders", "build"], ["Git", "git"], ["Worktrees", "worktree"], ["Claude", "claude"], ["Other", "other"]];

function legend(parts: [string, number][], select?: (name: string) => void) {
  const l = element("div", "", "legend");
  parts.forEach(([name, bytes], i) => {
    const text = `${name} ${size(bytes)}`;
    const entry = select ? key(button(text, () => select(name), `c${i % 6}`), `legend:${name}`) : element("span", text, `c${i % 6}`);
    l.append(entry);
  });
  return l;
}

function projects(): HTMLElement[] {
  // One after another: each walk already uses several threads.
  const all = app.projects();
  for (const p of all) if (!report(p).at) break;
  const total = (p: Project) => sum(scans.get(`project:${p.id}`)?.rows ?? []);
  return [...all].sort((a, b) => total(b) - total(a)).map((p) => {
    const scan = scans.get(`project:${p.id}`) ?? {};
    const rows = scan.rows ?? [];
    const c = element("section", "", "panel");
    const top = element("div", "", "top");
    top.append(element("h3", p.name), element("small", p.path), element("span", "", "space"), key(cleanBuild(rows), `clean:${p.id}`), element("span", size(sum(rows)), "size"));
    const parts = kinds.map(([name, s]): [string, number] => [name, sum(rows.filter((r) => r.section === s))]);
    c.append(top, state(scan) ?? "");
    if (scan.rows) {
      c.append(bar(parts.map(([n, b]) => [b, `${n}: ${size(b)}`]), sum(rows)), legend(parts));
      const id = `details:${p.id}`;
      c.append(key(button(expanded.has(id) ? "Hide details" : "Show details", () => { if (!expanded.delete(id)) expanded.add(id); render(); }), id));
      if (expanded.has(id)) {
        const sorted = [...rows].sort((a, b) => b.bytes - a.bytes);
        c.append(...sorted.map((r) => line(r, sorted[0].bytes)));
      }
    }
    return c;
  });
}

function overview(): (HTMLElement | undefined)[] {
  const drives = space();
  groups.forEach(group);
  const kept = views.slice(3).filter((k) => k !== "App caches" || rowsOf(k).length);
  const found: [string, number][] = kept.map((k) => [k, sum(rowsOf(k))]);
  const figures = element("div", "", "figures");
  const figure = (value: string, caption: string) => {
    const f = element("div");
    f.append(element("b", value), element("small", caption));
    figures.append(f);
  };
  for (const d of drives.drives ?? []) figure(size(d.free), `free of ${size(d.total)} on ${d.name}`);
  figure(size(found.reduce((a, [, b]) => a + b, 0)), "developer storage found");
  figure(size(sum(cleanable())), "can be cleaned safely");
  const limit = setting("storage.warnBelowGB", 10);
  const low = (drives.drives ?? []).filter((d) => d.free < limit * 1024 ** 3).map((d) => note(`Disk almost full: only ${size(d.free)} free on ${d.name}.`, "warn"));

  const main = drives.drives?.[0];
  const open = (name: string) => { view = name as Kind; render(); };
  const cards = element("div", "", "cards");
  for (const k of ["Projects" as Kind, ...kept]) {
    const scan = sources[k] ? group(sources[k][0]) : undefined;
    const rows = k === "Projects" ? [] : rowsOf(k);
    const b = key(button("", () => open(k)), `card:${k}`);
    b.append(element("h3", `${k}${k === "Projects" ? "" : ` · ${size(sum(rows))}`}`));
    b.append(element("small", k === "Projects" ? blurbs[k] : scan?.error ?? (scan?.at ? count(rows.length, "item") : "Measuring…")));
    for (const r of [...rows].sort((x, y) => y.bytes - x.bytes).slice(0, 3)) b.append(element("small", `${r.name}  ${size(r.bytes)}`));
    const merged = k === "Worktrees" ? rows.filter((r) => r.merged).length : 0;
    const clean = sum(cleanable().filter((r) => r.section === sources[k]?.[1]));
    if (merged) b.append(element("small", `${count(merged, "worktree")} already in main`));
    else if (clean) b.append(element("small", `${size(clean)} can be cleaned`));
    cards.append(b);
  }
  return [state(drives), figures, ...low,
    main ? bar(found.map(([n, b]) => [b, `${n}: ${size(b)}`]), main.total) : undefined, legend(found, open), cards];
}

function section(kind: Kind): (HTMLElement | undefined)[] {
  const scan = group(sources[kind]![0]);
  let rows = rowsOf(kind);
  const controls = element("div", "", "top");
  if (kind === "Build folders") {
    const chosen = setting<string[]>("storage.scanFolders", []);
    for (const f of chosen) {
      const b = button(`${f}  ✕`, () => setSetting("storage.scanFolders", chosen.filter((x) => x !== f)));
      b.setAttribute("aria-label", `Stop searching ${f}`);
      controls.append(key(b, `folder:${f}`));
    }
    controls.append(key(button("Add folder…", async () => {
      const picked = await open({ directory: true, multiple: true, title: "Folders to search for build folders" });
      if (picked) await setSetting("storage.scanFolders", [...new Set([...chosen, ...picked])]);
    }), "add-folder"), element("span", "", "space"));
    const age = key(element("select"), "age");
    age.setAttribute("aria-label", "Not changed in");
    for (const [days, text] of [[0, "Changed any time"], [30, "Not changed in 30 days"], [90, "Not changed in 90 days"], [365, "Not changed in a year"]] as const) {
      age.add(new Option(text, String(days), false, days === idleDays));
    }
    age.onchange = () => { idleDays = Number(age.value); render(); };
    controls.append(age);
    if (idleDays) rows = rows.filter((r) => r.changed === null || older(r, idleDays));
  }
  if (kind === "Docker") {
    controls.append(key(button("Remove unused…", async () => {
      if (!(await confirm("Remove unused Docker data?", "Removes stopped containers, dangling images and the build cache for good, not to the Recycle Bin. Volumes and tagged images stay.", "Remove unused"))) return;
      await run("storage_docker_prune");
      scans.delete("docker");
      render();
    }), "prune"));
  }
  const cards = kind === "Caches" || kind === "Versions" || kind === "Build folders" ? grouped(rows, (r) => r.detail.split(" · ")[0])
    : kind === "Claude" ? grouped(rows, (r) => (r.detail.includes("no longer exists") ? "Folders that no longer exist" : "Other folders"))
    : kind === "Worktrees" ? grouped(rows, (r) => r.owner ?? "")
    : rows.length ? [card(kind, rows)] : [];
  if (kind === "Worktrees") {
    cards.forEach((c, i) => {
      const owner = c.querySelector("h3")!;
      const mine = rows.filter((r) => r.owner === owner.textContent);
      owner.textContent = app.projects().find((p) => p.path === mine[0]?.owner)?.name ?? owner.textContent;
      const merged = mine.filter((r) => r.merged);
      const b = button("Remove merged…", () => removeAsked(merged, `Remove ${count(merged.length, "merged worktree")}?`,
        `${size(sum(merged))}. All their commits are in main and nothing is uncommitted. Branches are kept. Files git ignores in them are deleted with them.`, "Remove worktrees"));
      b.disabled = !merged.length;
      c.querySelector(".size")!.before(key(b, `merged:${i}`));
    });
  }
  return [controls.childElementCount ? controls : undefined, state(scan), ...cards, scan.rows && !cards.length ? note("Nothing found.") : undefined];
}

/** "Clean all…": the safe rows with a box each. */
function cleanAll() {
  const rows = cleanable().sort((a, b) => b.bytes - a.bytes);
  const dialog = element("dialog");
  const list = element("div", "", "list");
  const chosen = new Set(rows);
  const ok = button("", () => { dialog.close(); void removeAll([...chosen]); }, "primary");
  const update = () => {
    ok.textContent = `Move ${size(sum([...chosen]))} to the Recycle Bin`;
    ok.disabled = !chosen.size;
  };
  for (const r of rows) {
    const label = element("label");
    const box = element("input");
    box.type = "checkbox";
    box.checked = true;
    box.onchange = () => { if (box.checked) chosen.add(r); else chosen.delete(r); update(); };
    const what = element("span", `${r.name} · ${r.detail}`, "what");
    label.append(box, what, element("span", size(r.bytes), "size"));
    list.append(label);
  }
  update();
  const actions = element("menu");
  actions.append(button("Cancel", () => dialog.close()), ok);
  dialog.append(element("h2", "Clean all"), note("Caches, and build folders not changed for 90 days. Space is free once the Recycle Bin is emptied; a Go module cache is deleted for good."), list, actions);
  dialog.onclose = () => dialog.remove();
  root!.append(dialog);
  dialog.showModal();
}

const icons: Record<Kind, IconName> = {
  "This project": "folder", "Overview": "overview", "Projects": "folder", "Worktrees": "branch", "Caches": "refresh", "Build folders": "hammer",
  "Versions": "stack", "Claude": "asterisk", "Docker": "box", "Other": "doc", "App caches": "columns",
};

/** Under the rail: how full the disk is, and what removing does. */
function foot() {
  const box = element("div", "", "foot");
  const d = space().drives?.[0];
  if (d) box.append(element("b", `${size(d.free)} free of ${size(d.total)}`), bar([[d.total - d.free, ""]], d.total));
  box.append(element("p", "Folders go to the Recycle Bin. Space is free once it is emptied."));
  return box;
}

/** The sheet with everything on this computer, as the sidebar's storage row opens it on the Mac. */
export function openStorage() {
  const sheet = element("dialog", "", "storage-sheet");
  const whole = makeRoot();
  const tab = root;
  root = whole;
  view = "Overview";
  sheet.append(whole);
  sheet.onclose = () => {
    sheet.remove();
    root = tab;
    view = "This project";
    render();
  };
  document.body.append(sheet);
  sheet.showModal();
  render();
}

function makeRoot() {
  const made = element("div", "", "storage");
  const rail = element("div", "", "rail");
  rail.setAttribute("role", "navigation");
  rail.setAttribute("aria-label", "Storage views");
  made.append(rail, element("div", "", "body"));
  return made;
}

/** Draws the rail and the chosen view, keeping the focus and the scroll. */
function render() {
  if (!root?.isConnected || !root.offsetParent) return;
  const focused = (document.activeElement as HTMLElement | null)?.dataset.key;
  const [rail, body] = root.children as unknown as HTMLElement[];
  const titles = views.filter((k) => k !== "App caches" || (scans.get("caches")?.rows ?? []).some((r) => r.section === "apps"));
  rail.replaceChildren(element("h2", "Storage"), ...titles.filter((k) => k !== "This project").map((k) => {
    const b = key(button("", () => { view = k; render(); body.scrollTop = 0; }), `view:${k}`);
    const source = sources[k];
    const rows = source && scans.get(source[0])?.rows;
    b.append(icon(icons[k]), element("span", k), element("small", rows ? size(sum(rows.filter((r) => r.section === source[1]))) : ""));
    if (k === view) b.setAttribute("aria-current", "page");
    return b;
  }), foot());

  const used = view === "This project" ? [`project:${project.id}`, `folder:${project.id}:${folder}`]
    : view === "Overview" ? [...groups, "space"] : view === "Projects" ? app.projects().map((p) => `project:${p.id}`) : [sources[view]![0]];
  const content = view === "This project" ? thisProject() : view === "Overview" ? overview() : view === "Projects" ? projects() : section(view);
  if (view === "This project") {
    body.replaceChildren(...content.filter((e) => e !== undefined));
    if (focused) root.querySelector<HTMLElement>(`[data-key="${CSS.escape(focused)}"]`)?.focus();
    return;
  }
  const top = element("div", "", "top head");
  const running = used.some((k) => !scans.get(k)?.at);
  const times = used.map((k) => scans.get(k)?.at).filter((t) => t !== undefined);
  top.append(element("h2", view), element("span", "", "space"),
    element("small", running ? "Scanning…" : times.length ? `Scanned at ${new Date(Math.min(...times)).toLocaleTimeString()}` : ""),
    key(button("Rescan", () => { scans.clear(); render(); }), "rescan"));
  const clean = key(button("Clean all…", cleanAll), "clean-all");
  clean.title = "Caches and old build folders that are safe to remove";
  clean.disabled = !cleanable().length;
  top.append(clean, key(button("Done", () => root!.closest("dialog")?.close()), "done"));
  body.replaceChildren(top, note(blurbs[view]), ...content.filter((e) => e !== undefined));
  if (focused) root.querySelector<HTMLElement>(`[data-key="${CSS.escape(focused)}"]`)?.focus();
}

onSettings(() => {
  // Other folders to search, so the build folders are looked for again.
  scans.delete("build");
  render();
});

export const storage: View = {
  show(p, host) {
    if (p.id !== project?.id) folder = "";
    project = p;
    root ??= makeRoot();
    if (root.parentElement !== host) host.replaceChildren(root);
    render();
  },
};
