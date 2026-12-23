/** The task board: views, filters, board or list, drag and drop, selection and keys (Tasks/TasksView.swift). */
import "./board.css";
import { type View, app } from "./app";
import { actionsMenu, copyBranches, copyIds, move, project, propertyMenu, remove, setFields, type Kind } from "./board-actions";
import { cycleStrip, offerNext, refreshSheet } from "./board-cycles";
import { type Actions, openEditor } from "./board-editor";
import { markdown } from "./board-markdown";
import { question, quickMenu } from "./board-menu";
import {
  type Group, NONE, arranged, assigneeTitle, blockedIds, boardOf, builtIn, completedWindows, dayOf, daysUntil, fields, groupBy,
  groupings, optionsOf, orders, priorityTitle, properties, shortDay, titleOf,
} from "./board-rules";
import { addCommands } from "./commands";
import { type BoardState, type Project, type Task, canSend, ref, statuses } from "./model";
import { setting } from "./settings";
import { type IconName, icon } from "./icons";
import { button, confirm, element, emptyState, iconButton } from "./ui";

let dragged: string[] | null = null;
export const isDragging = () => dragged !== null;

/** What the owner has on the board of a project now; not saved. */
interface Local {
  query: string;
  selection: Set<string>;
  cursor: string | null;
  peek: string | null;
}
const locals = new Map<string, Local>();
const local = (pid: string) => locals.get(pid) ?? locals.set(pid, { query: "", selection: new Set(), cursor: null, peek: null }).get(pid)!;

const root = element("div", "", "tsk");
const top = element("div", "", "tsk-top");
const tools = element("div", "", "tsk-bar");
const search = element("input");
const chips = element("div", "", "tsk-chips");
const body = element("div", "", "tsk-body");
const peek = element("aside", "", "tsk-peek");
const options = element("div", "", "tsk-options");
let shownId = "";
let drawn = "";

search.placeholder = "Search tasks or ids";
search.setAttribute("aria-label", "Search tasks");
search.oninput = () => {
  local(shownId).query = search.value;
  draw(project(shownId));
};
search.onkeydown = (e) => {
  if (e.key === "Enter" || e.key === "Escape") {
    e.preventDefault();
    body.focus();
  }
};
body.tabIndex = 0;
body.setAttribute("aria-label", "Tasks");
peek.setAttribute("aria-label", "Peek");
options.hidden = true;
options.setAttribute("aria-label", "Display options");
const searchBox = element("label", "", "tsk-search");
searchBox.append(icon("search"), search);
tools.append(searchBox, chips);
root.append(top, tools, body, peek, options);

export const tasks: View = {
  show(p, host) {
    const fresh = shownId !== p.id;
    if (fresh) {
      shownId = p.id;
      drawn = "";
      options.hidden = true;
      search.value = local(p.id).query;
    }
    if (root.parentElement !== host) host.replaceChildren(root);
    rollCycles();
    // An agent's hook often changes nothing here; the day is in it for "Today" and the cycles.
    const signature = `${dayOf(new Date())}${JSON.stringify(p)}`;
    if (signature !== drawn) {
      drawn = signature;
      draw(p);
      refreshSheet();
      offerNext(p);
    }
    if (fresh && document.activeElement === document.body) body.focus();
  },
};

/** Dated cycles end and are made by the clock: once a day for every project that has any. */
const rolled = new Set<string>();
function rollCycles() {
  for (const p of app.projects()) {
    const key = `${p.id} ${dayOf(new Date())}`;
    if (rolled.has(key) || !(p.cycles?.some((c) => c.start && !c.record) || p.cycleSettings?.ahead)) continue;
    rolled.add(key);
    queueMicrotask(() => app.change("roll_cycles", { project: p.id }));
  }
}
setInterval(() => root.isConnected && root.offsetParent && app.redraw(), 600_000);

// MARK: drawing

/** Saves what the board shows, and shows it before the save is back. */
function saveBoard(pid: string, edit: (b: BoardState) => void) {
  const p = project(pid);
  const board = boardOf(p);
  edit(board);
  p.taskBoard = board;
  drawn = "";
  draw(p);
  app.change("set_board", { project: pid, board });
}

function draw(p: Project) {
  const here = local(p.id);
  const state = boardOf(p);
  const active = document.activeElement as HTMLElement | null;
  const fk = active && root.contains(active) ? active.dataset.fk : undefined;
  const scrolls = [body, ...body.querySelectorAll<HTMLElement>("[data-scroll]")].map((e) => [e.dataset.scroll ?? "", e.scrollLeft, e.scrollTop] as const);

  const ids = new Set(p.tasks.map((t) => t.id));
  for (const id of here.selection) if (!ids.has(id)) here.selection.delete(id);

  const add = button("New task", () => newTask(p.id), "primary");
  add.dataset.fk = "add-task";
  top.replaceChildren(viewTabs(p, state), element("span", "", "space"), cycleStrip(p), add);
  drawTools(p, state);
  const blocked = blockedIds(p);
  const groups = arranged(p, state, here.query, blocked);
  body.replaceChildren(...(state.options.layout === "list" ? list(p, state, groups, blocked) : [boardView(p, state, groups, blocked)]));
  drawPeek(p);
  if (!options.hidden) drawOptions(p);

  for (const [key, x, y] of scrolls) {
    const e = key ? body.querySelector<HTMLElement>(`[data-scroll="${CSS.escape(key)}"]`) : body;
    if (e) Object.assign(e, { scrollLeft: x, scrollTop: y });
  }
  if (fk && !root.contains(document.activeElement)) (root.querySelector<HTMLElement>(`[data-fk="${CSS.escape(fk)}"]`) ?? body).focus({ preventScroll: true });
}

function viewTabs(p: Project, state: BoardState) {
  const views = [...builtIn, ...(p.taskViews ?? [])];
  const picked = views.find((v) => v.id === state.view) ?? builtIn[0];
  const own = !builtIn.some((v) => v.id === picked.id);
  const same = (a: object, b: object) => JSON.stringify(a, Object.keys(flat(a)).sort()) === JSON.stringify(b, Object.keys(flat(b)).sort());
  const changed = !same(state.filters.values, picked.filters.values) || (own && !same(state.options, picked.options));
  const out = element("div", "", "tsk-views");
  for (const v of views) {
    const b = button(v.name, () => pickView(p.id, v.id), "tsk-view");
    b.dataset.fk = `view${v.id}`;
    if (v.id === picked.id) b.setAttribute("aria-current", "true");
    if (!builtIn.some((x) => x.id === v.id)) {
      b.title = "Right-click to rename or delete";
      b.oncontextmenu = (e) => {
        e.preventDefault();
        quickMenu(v.name, () => [
          { title: "Rename…", run: () => renameView(p.id, v.id) },
          { title: "Delete view", run: () => deleteView(p.id, v.id) },
        ], { x: e.clientX, y: e.clientY });
      };
    }
    out.append(b);
  }
  if (changed && own) {
    out.append(button(`Save changes to “${picked.name}”`, () => updateView(p.id, picked.id)), button("Discard", () => pickView(p.id, picked.id)));
  }
  const add = changed ? button("Save View…", () => saveView(p.id), "link tsk-save") : iconButton("plus", "Save what the board shows as a new view…", () => saveView(p.id));
  add.setAttribute("aria-label", "Save view");
  out.append(add);
  return out;
}

/** Every key in an object and the ones inside it, so two can be compared whatever order they were written in. */
function flat(o: object): Record<string, unknown> {
  return Object.entries(o).reduce((all, [k, v]) => ({ ...all, [k]: v, ...(v && typeof v === "object" ? flat(v) : {}) }), {});
}

function pickView(pid: string, id: string) {
  const v = [...builtIn, ...(project(pid).taskViews ?? [])].find((x) => x.id === id)!;
  saveBoard(pid, (b) => {
    b.view = v.id;
    b.filters = structuredClone(v.filters);
    // The built-in views set only the filters, so the layout picked stays.
    if (!builtIn.includes(v)) b.options = structuredClone(v.options);
  });
}

async function saveView(pid: string) {
  const answer = await question("Save view", "Keeps the filters, grouping and display options shown now, as a tab above the board.", ["Save"], "");
  const name = answer?.text.trim();
  if (!name) return;
  const p = project(pid);
  const { filters, options: o } = boardOf(p);
  const id = crypto.randomUUID().toUpperCase();
  await app.change("set_task_views", { project: pid, views: [...(p.taskViews ?? []), { id, name, filters, options: o }] });
  saveBoard(pid, (b) => (b.view = id));
}

const setViews = (pid: string, edit: (views: NonNullable<Project["taskViews"]>) => Project["taskViews"]) =>
  app.change("set_task_views", { project: pid, views: edit(project(pid).taskViews ?? []) });

function updateView(pid: string, id: string) {
  const { filters, options: o } = boardOf(project(pid));
  return setViews(pid, (all) => all.map((v) => (v.id === id ? { ...v, filters, options: o } : v)));
}

async function renameView(pid: string, id: string) {
  const old = project(pid).taskViews?.find((v) => v.id === id)?.name;
  const answer = await question("Rename view", "A new name for this view.", ["Rename"], old);
  const name = answer?.text.trim();
  if (name) await setViews(pid, (all) => all.map((v) => (v.id === id ? { ...v, name } : v)));
}

async function deleteView(pid: string, id: string) {
  if (await confirm("Delete this view?", "The tasks stay as they are.", "Delete")) await setViews(pid, (all) => all.filter((v) => v.id !== id));
}

function filterMenu(pid: string, field?: string, at?: { x: number; y: number }): void {
  const picked = () => boardOf(project(pid)).filters.values;
  if (!field) {
    return quickMenu("Filter by", () => fields.map(([f, title]) => ({
      title,
      detail: String(picked()[f]?.length || ""),
      run: () => filterMenu(pid, f, at),
    })), at);
  }
  quickMenu(`Filter: ${fields.find((f) => f[0] === field)![1]}`, () => optionsOf(field, project(pid)).map((v) => ({
    title: titleOf(field, v, project(pid)),
    checked: picked()[field]?.includes(v),
    keepsOpen: true,
    run: () => saveBoard(pid, (b) => {
      const values = b.filters.values[field] ?? [];
      b.filters.values[field] = values.includes(v) ? values.filter((x) => x !== v) : [...values, v];
      if (!b.filters.values[field].length) delete b.filters.values[field];
    }),
  })), at);
}

function drawTools(p: Project, state: BoardState) {
  const here = local(p.id);
  const under = (e: MouseEvent) => {
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
    return { x: r.left, y: r.bottom + 4 };
  };
  const set = Object.entries(state.filters.values).filter(([, v]) => v.length);
  const out: HTMLElement[] = set.map(([f, values]) => {
    const chip = button(`${fields.find((x) => x[0] === f)?.[1] ?? f}: ${values.map((v) => titleOf(f, v, p)).join(", ")}`, () => {}, "tsk-chip");
    chip.onclick = (e) => filterMenu(p.id, f, under(e));
    chip.dataset.fk = `chip${f}`;
    return chip;
  });
  const add = button("", () => {}, "link tsk-filter");
  add.append(icon("filter"), "Filter", icon("down"));
  add.onclick = (e) => filterMenu(p.id, undefined, under(e));
  add.title = "Add a filter (F)";
  add.dataset.fk = "filter";
  out.push(add);
  if (set.length || here.query) {
    out.push(button("Clear", () => {
      here.query = search.value = "";
      saveBoard(p.id, (b) => (b.filters = { values: {} }));
    }));
  }
  out.push(element("span", "", "space"));
  if (here.selection.size) {
    out.push(element("small", `${here.selection.size} selected`), button("Actions…", () => actionsMenu(p.id, targets(p.id), (id) => open(p.id, id))));
  }
  const layout = element("div", "", "segmented");
  layout.setAttribute("role", "group");
  layout.setAttribute("aria-label", "Show as list or board");
  for (const [kind, name, title] of [["list", "list", "List"], ["board", "columns", "Board"]] as const) {
    const b = iconButton(name, title, () => state.options.layout === kind || toggleLayout(p.id));
    b.setAttribute("aria-pressed", String(state.options.layout === kind));
    b.dataset.fk = `layout-${kind}`;
    layout.append(b);
  }
  const display = iconButton("sliders", "Display options", () => {
    options.hidden = !options.hidden;
    if (!options.hidden) drawOptions(project(p.id));
    display.setAttribute("aria-expanded", String(!options.hidden));
  });
  display.dataset.fk = "display";
  display.setAttribute("aria-expanded", String(!options.hidden));
  out.push(layout, display);
  chips.replaceChildren(...out);
}

// The editor's focus goes back to a card that may have been drawn again since.
document.querySelector("#task")!.addEventListener("close", () =>
  setTimeout(() => {
    if (document.activeElement !== document.body || !root.offsetParent) return;
    (cards().find((c) => c.dataset.id === local(shownId).cursor) ?? body).focus({ preventScroll: true });
  }));

const toggleLayout = (pid: string) => saveBoard(pid, (b) => (b.options.layout = b.options.layout === "board" ? "list" : "board"));

document.addEventListener("pointerdown", (e) => {
  const t = e.target as HTMLElement;
  if (!options.hidden && !options.contains(t) && t.dataset.fk !== "display") options.hidden = true;
});
options.onkeydown = (e) => {
  if (e.key !== "Escape") return;
  options.hidden = true;
  chips.querySelector<HTMLElement>('[data-fk="display"]')?.focus();
};

function drawOptions(p: Project) {
  const o = boardOf(p).options;
  const active = document.activeElement as HTMLElement | null;
  const fk = active && options.contains(active) ? active.dataset.fk : undefined;
  const choice = (label: string, key: "group" | "subgroup" | "order" | "completed", values: [string, string][]) => {
    const row = element("label", label);
    const select = element("select");
    select.dataset.fk = `o-${key}`;
    for (const [v, title] of values) {
      const item = element("option", title);
      item.value = v;
      select.append(item);
    }
    select.value = o[key] ?? "";
    select.onchange = () => saveBoard(p.id, (b) => {
      if (select.value) b.options[key] = select.value;
      else delete b.options[key];
    });
    row.append(select);
    return row;
  };
  const check = (label: string, key: "showEmptyGroups" | "showCanceled") => {
    const row = element("label", label, "tsk-check");
    const box = element("input");
    box.type = "checkbox";
    box.checked = o[key];
    box.dataset.fk = `o-${key}`;
    box.onchange = () => saveBoard(p.id, (b) => (b.options[key] = box.checked));
    row.prepend(box);
    return row;
  };
  const props = element("div", "", "row");
  for (const [key, title] of properties) {
    const on = o.shown.includes(key);
    const b = button(title, () => saveBoard(p.id, (b) => (b.options.shown = properties.map((x) => x[0]).filter((x) => (x === key ? !on : o.shown.includes(x))))), "tsk-chip");
    b.setAttribute("aria-pressed", String(on));
    b.dataset.fk = `o-${key}`;
    props.append(b);
  }
  options.replaceChildren(
    choice("Grouping", "group", groupings),
    choice(o.layout === "board" ? "Swimlanes" : "Sub-grouping", "subgroup", [["", "None"], ...groupings.filter((g) => g[0] !== o.group)]),
    choice("Ordering", "order", orders),
    choice("Completed tasks", "completed", completedWindows),
    check("Show empty groups", "showEmptyGroups"),
    check("Show canceled tasks", "showCanceled"),
    element("small", "Properties"), props);
  if (fk) options.querySelector<HTMLElement>(`[data-fk="${fk}"]`)?.focus();
}

/** The sub-groups of a group in the list, or the swimlanes of the board. */
function subgroups(p: Project, state: BoardState, list: Task[], blocked: Set<string>) {
  const by = state.options.subgroup;
  return by && by !== state.options.group ? groupBy(p, [...new Set(list)], by, blocked) : [];
}

function boardView(p: Project, state: BoardState, groups: Group[], blocked: Set<string>) {
  const lanes = subgroups(p, state, groups.flatMap((g) => g.tasks), blocked);
  const out = element("div", "", lanes.length ? "tsk-board tsk-lanes" : "tsk-board");
  out.dataset.scroll = "board";
  const parents = subProgress(p);
  const cell = (g: Group, i: number, lane: Group | undefined, inLane: Set<Task> | undefined) => {
    const column = element("section", "", "tsk-column");
    column.dataset.scroll = `${g.value} ${lane?.value ?? ""}`;
    const members = inLane ? g.tasks.filter((t) => inLane.has(t)) : g.tasks;
    if (!lane) column.append(groupHead(p, g, members.length, [g]));
    column.append(...members.map((t) => card(p, state, t, i, blocked, parents)));
    drop(column, p.id, lane ? [g, lane] : [g], members);
    return column;
  };
  if (!lanes.length) out.append(...groups.map((g, i) => cell(g, i, undefined, undefined)));
  else {
    const heads = element("div", "", "tsk-lane");
    heads.append(...groups.map((g) => groupHead(p, g, g.tasks.length, [g])));
    out.append(heads);
    for (const lane of lanes) {
      const row = element("div", "", "tsk-lane");
      const inLane = new Set(lane.tasks);
      row.append(...groups.map((g, i) => cell(g, i, lane, inLane)));
      out.append(groupHead(p, lane, lane.tasks.length, [lane]), row);
    }
  }
  if (!groups.length) out.append(emptyState("filter", "No tasks match the search and filters."));
  return out;
}

function list(p: Project, state: BoardState, groups: Group[], blocked: Set<string>): HTMLElement[] {
  if (!groups.length) return [emptyState("filter", "No tasks match the search and filters.")];
  const parents = subProgress(p);
  return groups.map((g) => {
    const section = element("section", "", "tsk-list");
    section.append(groupHead(p, g, g.tasks.length, [g]));
    const rows = (tasks: Task[], into: Group[]) => {
      const box = element("div");
      box.append(...tasks.map((t) => card(p, state, t, 0, blocked, parents)));
      drop(box, p.id, into, tasks);
      return box;
    };
    const subs = subgroups(p, state, g.tasks, blocked);
    if (!subs.length) section.append(rows(g.tasks, [g]));
    for (const s of subs) section.append(groupHead(p, s, s.tasks.length, [g, s]), rows(s.tasks, [g, s]));
    return section;
  });
}

function groupHead(p: Project, g: Group, n: number, into: Group[]) {
  const head = element("h3", "", "tsk-head");
  const add = iconButton("plus", `New task in ${g.title}`, () => newTask(p.id, into));
  add.dataset.fk = `new${into.map((x) => x.value).join()}`;
  const tint = g.field === "status" ? element("i", "", `tsk-dot ${g.value}`) : g.field === "priority" ? icon("flag", `solid tsk-${g.value}`) : icon(g.field === "assignee" ? "person" : "estimate");
  head.append(tint, element("span", g.title), element("small", String(n)), add);
  return head;
}

function subProgress(p: Project) {
  const out = new Map<string, [number, number]>();
  for (const t of p.tasks) {
    if (!t.parent) continue;
    const n = out.get(t.parent) ?? out.set(t.parent, [0, 0]).get(t.parent)!;
    if (t.status === "done") n[0]++;
    if (t.status !== "canceled") n[1]++;
  }
  return out;
}

/** A card on the board, or a row in the list. */
function card(p: Project, state: BoardState, t: Task, column: number, blocked: Set<string>, parents: Map<string, [number, number]>) {
  const here = local(p.id);
  const shown = new Set(state.options.shown);
  const c = element("div", "", "tsk-card");
  c.tabIndex = 0;
  c.setAttribute("role", "button");
  c.dataset.key = c.dataset.id = t.id;
  c.dataset.fk = `c${column} ${t.id}`;
  c.dataset.col = String(column);
  if (here.selection.has(t.id)) c.setAttribute("aria-pressed", "true");
  if (t.status === "canceled") c.classList.add("canceled");

  const listed = state.options.layout === "list";
  const span = (text: string, className = "", title = "") => Object.assign(element("span", text, className), { title });
  const mark = (name: IconName, text: string, title: string, className = "") => {
    const m = span("", `tsk-mark ${className}`, `${title}: ${text}`);
    m.append(icon(name), text);
    return m;
  };
  const priority = t.priority ?? "none";
  const flag = () => {
    const f = span("", `tsk-flag tsk-${priority}`, priorityTitle(priority));
    f.append(icon(priority === "none" ? "minus" : "flag", priority === "none" ? "" : "solid"));
    return f;
  };
  const stuck = () => {
    const b = span("", "blocked", "Blocked");
    b.append(icon("blocked"));
    b.setAttribute("aria-label", "Blocked");
    return b;
  };
  const due = shown.has("dueDate") && t.dueDate && t.status !== "done" && t.status !== "canceled" ? daysUntil(t.dueDate) : null;
  // On a card only when near or past; in the list always.
  const dueMark = due !== null && (due <= 7 || listed)
    ? mark("calendar", due === 0 ? "Today" : due === 1 ? "Tomorrow" : shortDay(t.dueDate!), due < 0 ? "Overdue" : "Due", due < 0 ? "blocked" : "")
    : null;
  const labels = shown.has("labels") ? (t.labels ?? []).slice(0, 3).map((l) => span(l, "tsk-label")) : [];
  if (shown.has("labels") && (t.labels?.length ?? 0) > 3) labels.push(span(`+${t.labels!.length - 3}`, "tsk-mark"));
  const subtasks = shown.has("subtasks") && parents.has(t.id) ? mark("tasks", parents.get(t.id)!.join("/"), "Sub-tasks done") : null;
  const estimate = shown.has("estimate") && t.estimate ? mark("estimate", String(t.estimate), t.estimate === 1 ? "Point" : "Points") : null;
  const title = span(t.title, "tsk-title");
  const present = (...e: (Node | null | false)[]) => e.filter((x): x is Node => !!x);
  let send: HTMLElement | null = null;
  if (canSend(t)) {
    send = iconButton("send", "Send to dev", (e) => {
      e.stopPropagation();
      app.send(project(p.id), t);
    });
    send.classList.add("tsk-send");
  }

  if (listed) {
    const status = span("", `tsk-dot ${t.status}`, statuses.find((s) => s[0] === t.status)?.[1] ?? t.status);
    c.append(...present(
      shown.has("priority") && flag(), shown.has("id") && span(ref(p, t), "tsk-id"), status, title, blocked.has(t.id) && stuck(),
      span("", "space"), ...labels, subtasks, estimate, dueMark,
      shown.has("assignee") && span(t.assignee === undefined ? "" : assigneeTitle(t.assignee), "tsk-who", "Assignee"), send));
  } else {
    const head = span("", "tsk-marks");
    head.append(...present(shown.has("id") && span(ref(p, t), "tsk-id"), blocked.has(t.id) && stuck(), span("", "space")));
    if (t.status === "dev" && t.session) head.append(icon("terminal", "tsk-running"));
    if (send) head.append(send);
    const line = span("", "tsk-line-title");
    if (shown.has("priority") && priority !== "none") line.append(flag());
    line.append(title);
    const meta = span("", "tsk-marks");
    const source = t.source && !t.source.startsWith("Added by") ? mark(t.source.toLowerCase().includes("claude") ? "asterisk" : "globe", "", "Source") : null;
    if (source) source.title = t.source!;
    const cycle = p.cycles?.find((x) => x.id === t.cycle)?.name;
    meta.append(...present(source, !!cycle && mark("refresh", cycle!, "Cycle"),
      shown.has("assignee") && t.assignee !== undefined && mark("person", assigneeTitle(t.assignee), "Assignee"), subtasks, dueMark, estimate, ...labels));
    c.append(head, line);
    // Every step of a plan would preview the same lines.
    if (shown.has("description") && t.detail && !t.agentKey?.includes(":plan:")) c.append(span(t.detail.slice(0, 160).replace(/[#*`>]+/g, ""), "tsk-preview"));
    c.append(meta);
  }

  c.onfocus = () => {
    here.cursor = t.id;
    if (here.peek && here.peek !== t.id) {
      here.peek = t.id;
      drawPeek(project(p.id));
    }
  };
  c.onclick = (e) => {
    if (e.ctrlKey || e.metaKey) toggleSelect(p.id, t.id);
    else if (e.shiftKey && here.cursor) {
      const all = cards().map((x) => x.dataset.id!);
      const [a, b] = [all.indexOf(here.cursor), all.indexOf(t.id)].sort((x, y) => x - y);
      if (a >= 0) for (const id of all.slice(a, b + 1)) here.selection.add(id);
      here.cursor = t.id;
      draw(project(p.id));
    } else open(p.id, t.id);
  };
  c.onmousedown = (e) => e.shiftKey && e.preventDefault(); // no text selection
  c.oncontextmenu = (e) => {
    e.preventDefault();
    here.cursor = t.id;
    const ids = here.selection.has(t.id) ? [...here.selection] : [t.id];
    actionsMenu(p.id, ids, (id) => open(p.id, id), e.clientX || e.clientY ? { x: e.clientX, y: e.clientY } : undefined);
  };
  c.draggable = true;
  c.ondragstart = (e) => {
    dragged = here.selection.has(t.id) ? [...here.selection] : [t.id];
    e.dataTransfer!.effectAllowed = "move";
    e.dataTransfer!.setData("text/plain", ref(p, t));
  };
  c.ondragend = () => {
    dragged = null;
    drawn = "";
    app.redraw();
  };
  return c;
}

/** A drop into a group (and swimlane) gives the tasks its values; in manual order also the spot. */
function drop(target: HTMLElement, pid: string, into: Group[], members: Task[]) {
  target.ondragover = (e) => {
    if (!dragged) return;
    e.preventDefault();
    target.classList.add("over");
  };
  target.ondragleave = (e) => {
    if (!target.contains(e.relatedTarget as Node)) target.classList.remove("over");
  };
  target.ondrop = async (e) => {
    e.preventDefault();
    target.classList.remove("over");
    const ids = dragged;
    dragged = null;
    if (!ids) return;
    const manual = boardOf(project(pid)).options.order === "manual";
    // The upper half of a card drops before it, the lower half before the next.
    const over = (e.target as Element).closest<HTMLElement>(".tsk-card");
    let before: string | null = null;
    if (over && manual) {
      const r = over.getBoundingClientRect();
      const i = members.findIndex((t) => t.id === over.dataset.id);
      before = (e.clientY < r.top + r.height / 2 ? members[i] : members[i + 1])?.id ?? null;
    }
    // Into a label group the label is added and the one it came from kept, as the drag does not say which it left.
    for (const g of into) {
      if (g.field === "status") continue;
      const key = g.field === "label" ? (g.value === NONE ? "labels" : "addLabel") : g.field;
      const value = g.field === "label" && g.value === NONE ? "" : g.value;
      if (["priority", "assignee", "labels", "addLabel", "cycle", "milestone"].includes(key)) await setFields(pid, ids, { [key]: value });
    }
    const status = into.find((g) => g.field === "status")?.value;
    const tasks = project(pid).tasks.filter((t) => ids.includes(t.id));
    if (status) await move(pid, manual ? ids : tasks.filter((t) => t.status !== status).map((t) => t.id), status, before);
    else if (before) {
      for (const s of new Set(tasks.map((t) => t.status))) await move(pid, tasks.filter((t) => t.status === s).map((t) => t.id), s, before);
    }
  };
}

function drawPeek(p: Project) {
  const t = p.tasks.find((x) => x.id === local(p.id).peek);
  peek.hidden = !t;
  if (!t) return peek.replaceChildren();
  const status = statuses.find((s) => s[0] === t.status)?.[1];
  peek.replaceChildren(
    element("small", `${ref(p, t)} · ${status} · ${priorityTitle(t.priority ?? "none")} · ${assigneeTitle(t.assignee)}`),
    element("h2", t.title),
    markdown(t.detail ?? ""),
    button("Open", () => open(p.id, t.id)));
}

// MARK: opening, selecting, keys

function open(pid: string, id: string) {
  const p = project(pid);
  const t = p.tasks.find((x) => x.id === id);
  local(pid).peek = null;
  drawPeek(p);
  if (t) openEditor(p, t, app);
}

/** A new task takes the values of the group it was asked for in, or else of the filters that keep one value each. */
function newTask(pid: string, into: Group[] = []) {
  const p = project(pid);
  openEditor(p, null, app, preset(p, into));
}

function preset(p: Project, into: Group[] = []) {
  const out: Record<string, string> = {};
  const give = (field: string, value: string) => {
    if (value === NONE || field === "blocked" || field === "agent") return;
    out[field === "label" ? "labels" : field] = value;
  };
  for (const [field, values] of Object.entries(boardOf(p).filters.values)) if (values.length === 1) give(field, values[0]);
  for (const g of into) give(g.field, g.value);
  return out;
}

/** Opens the task in the editor, or an empty one for a new task. */
export function editTask(p: Project, t: Task | null, actions: Actions) {
  openEditor(p, t, actions, t ? {} : preset(p));
}

const cards = () => [...body.querySelectorAll<HTMLElement>(".tsk-card")];

function toggleSelect(pid: string, id: string) {
  const here = local(pid);
  if (!here.selection.delete(id)) here.selection.add(id);
  here.cursor = id;
  draw(project(pid));
}

/** What a key or menu acts on: the selection, else the card the keys are on. */
function targets(pid: string) {
  const here = local(pid);
  if (here.selection.size) return [...here.selection];
  return project(pid).tasks.some((t) => t.id === here.cursor) ? [here.cursor!] : [];
}

/** Up and down in the column, left and right to the nearest column with cards, at the same height or its last card. */
function step(to: "up" | "down" | "left" | "right", extend = false) {
  const all = cards();
  const at = all.find((c) => c === document.activeElement) ?? all.find((c) => c.dataset.id === local(shownId).cursor);
  let next = all[0];
  if (at) {
    const columns: HTMLElement[][] = [];
    for (const c of all) (columns[Number(c.dataset.col)] ??= []).push(c);
    let col = Number(at.dataset.col);
    const row = columns[col].indexOf(at);
    if (to === "up") next = columns[col][Math.max(0, row - 1)];
    else if (to === "down") next = columns[col][Math.min(columns[col].length - 1, row + 1)];
    else {
      const d = to === "right" ? 1 : -1;
      do col += d;
      while (col >= 0 && col < columns.length && !columns[col]);
      next = columns[col]?.[Math.min(row, columns[col].length - 1)] ?? at;
    }
  }
  if (!next) return;
  if (extend) {
    const here = local(shownId);
    for (const c of [at, next]) if (c) here.selection.add(c.dataset.id!);
    for (const c of all) if (here.selection.has(c.dataset.id!)) c.setAttribute("aria-pressed", "true");
    drawTools(project(shownId), boardOf(project(shownId)));
  }
  next.focus();
  next.scrollIntoView({ block: "nearest", inline: "nearest" });
}

/** To the next or previous column of the board, each column's cards together. */
async function shift(delta: number) {
  const state = boardOf(project(shownId));
  if (state.options.group !== "status") return;
  const columns = arranged(project(shownId), state, local(shownId).query, blockedIds(project(shownId))).map((g) => g.value);
  const picked = new Set(targets(shownId));
  const moves = columns.map((s, i) => [columns[i + delta], project(shownId).tasks.filter((t) => t.status === s && picked.has(t.id)).map((t) => t.id)] as const);
  for (const [to, ids] of moves) if (to && ids.length) await move(shownId, ids, to);
}

const property = (kind: Kind) => () => propertyMenu(shownId, targets(shownId), kind);
const onCard = () => local(shownId).cursor;

/** The board's keys, as Tasks/TaskKeys.swift, with Ctrl for Cmd: id, title, keys, what they do. */
const keys: [string, string, string, () => unknown][] = [
  ["tasks.new", "New task", "c", () => newTask(shownId)],
  ["tasks.open", "Open task", "return", () => onCard() && open(shownId, onCard()!)],
  ["tasks.peek", "Peek at task", "space", () => {
    const here = local(shownId);
    here.peek = here.peek === here.cursor ? null : here.cursor;
    drawPeek(project(shownId));
  }],
  ["tasks.back", "Close peek or clear selection", "escape", () => {
    const here = local(shownId);
    if (here.peek) here.peek = null;
    else here.selection.clear();
    draw(project(shownId));
  }],
  ["tasks.down", "Next task", "j", () => step("down")],
  ["tasks.up", "Previous task", "k", () => step("up")],
  ["tasks.left", "Task in the column on the left", "left", () => step("left")],
  ["tasks.right", "Task in the column on the right", "right", () => step("right")],
  ["tasks.select", "Select task", "x", () => onCard() && toggleSelect(shownId, onCard()!)],
  ["tasks.extendDown", "Extend selection down", "shift+down", () => step("down", true)],
  ["tasks.extendUp", "Extend selection up", "shift+up", () => step("up", true)],
  ["tasks.extendLeft", "Extend selection left", "shift+left", () => step("left", true)],
  ["tasks.extendRight", "Extend selection right", "shift+right", () => step("right", true)],
  ["tasks.selectAll", "Select all in group", "cmd+a", () => {
    const at = cards().find((c) => c.dataset.id === onCard());
    for (const c of at ? at.parentElement!.querySelectorAll<HTMLElement>(".tsk-card") : cards()) local(shownId).selection.add(c.dataset.id!);
    draw(project(shownId));
  }],
  ["tasks.status", "Set status…", "s", property("status")],
  ["tasks.priority", "Set priority…", "p", property("priority")],
  ["tasks.labels", "Set labels…", "l", property("labels")],
  ["tasks.assignee", "Assign…", "a", property("assignee")],
  ["tasks.estimate", "Set estimate…", "e", property("estimate")],
  ["tasks.dueDate", "Set due date…", "shift+d", property("dueDate")],
  ["tasks.delete", "Delete task…", "cmd+delete", () => remove(shownId, targets(shownId))],
  ["tasks.copyId", "Copy task ID", "cmd+.", () => copyIds(shownId, targets(shownId))],
  ["tasks.copyBranch", "Copy branch name", "shift+cmd+.", () => copyBranches(shownId, targets(shownId))],
  ["tasks.actions", "Task actions…", "cmd+k", () => actionsMenu(shownId, targets(shownId), (id) => open(shownId, id))],
  ["tasks.search", "Search tasks", "/", () => search.focus()],
  ["tasks.addFilter", "Add filter…", "f", () => filterMenu(shownId)],
  ["tasks.moveRight", "Move to the next column", "alt+cmd+right", () => shift(1)],
  ["tasks.moveLeft", "Move to the previous column", "alt+cmd+left", () => shift(-1)],
  ["tasks.toggleLayout", "Switch between board and list", "", () => toggleLayout(shownId)],
  ["tasks.toggleCanceled", "Show or hide canceled tasks", "", () => saveBoard(shownId, (b) => (b.options.showCanceled = !b.options.showCanceled))],
  ["tasks.saveView", "Save view…", "", () => saveView(shownId)],
];
/** Also run a command and are not rebound. */
const aliases: Record<string, string> = { down: "tasks.down", up: "tasks.up", "cmd+f": "tasks.search", delete: "tasks.delete", backspace: "tasks.delete" };
addCommands(...keys.map(([id, title, , run]) => ({ id, title, run, when: () => !!root.offsetParent })));

/** A shortcut with its words in one order, so "cmd+shift+x" and "shift+cmd+x" are the same. */
const normal = (text: string) => {
  const parts = text.toLowerCase().replace(/ctrl/g, "cmd").split("+");
  const key = parts.pop()!;
  return [...parts.sort(), key].join("+");
};

function pressed(e: KeyboardEvent) {
  const named: Record<string, string> = { ArrowUp: "up", ArrowDown: "down", ArrowLeft: "left", ArrowRight: "right", Enter: "return", " ": "space" };
  const key = e.code === "Period" ? "." : e.code === "Slash" ? "/" : (named[e.key] ?? e.key.toLowerCase());
  const mods = [e.altKey && "alt", (e.ctrlKey || e.metaKey) && "cmd", e.shiftKey && key !== "/" && "shift"].filter(Boolean);
  return [...mods.sort(), key].join("+");
}

// Only from a card or the board itself, so single letters never take what is typed, or a button's Enter.
body.onkeydown = (e) => {
  const target = e.target as HTMLElement;
  if ((target !== body && !target.classList.contains("tsk-card")) || e.isComposing) return;
  const own = setting<Record<string, string>>("keys", {});
  const stroke = pressed(e);
  const hit = keys.find(([id, , k]) => {
    const bound = own[id] ?? k;
    return bound && normal(bound) === stroke;
  }) ?? keys.find(([id]) => id === aliases[stroke]);
  if (!hit) return;
  e.preventDefault();
  e.stopPropagation();
  if (e.repeat && !/\.(up|down|left|right|extend)/.test(hit[0])) return;
  hit[3]();
};
