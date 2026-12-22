/** The rules of the board's views and cycles, as Tasks/TaskGroups.swift, TaskSavedViews.swift and CycleRules.swift. */
import { type BoardState, type Cycle, type Project, type SavedView, type Task, type ViewOptions, isOpen, priorities, ref, statuses } from "./model";

export const ME = "@me";
export const NONE = "(none)";
export const estimates = [1, 2, 3, 5, 8];
export const properties: [string, string][] = [
  ["id", "ID"], ["priority", "Priority"], ["description", "Description"], ["labels", "Labels"],
  ["assignee", "Assignee"], ["estimate", "Estimate"], ["dueDate", "Due date"], ["subtasks", "Sub-tasks"],
];
export const fields: [string, string][] = [
  ["status", "Status"], ["priority", "Priority"], ["assignee", "Assignee"], ["label", "Label"],
  ["cycle", "Cycle"], ["milestone", "Milestone"], ["blocked", "Has a blocker"], ["agent", "Filed by an agent"],
];
export const groupings = fields.slice(0, 6);
export const orders: [string, string][] = [["manual", "Manual"], ["priority", "Priority"], ["created", "Created"], ["updated", "Updated"], ["due", "Due date"]];
export const completedWindows: [string, string][] = [["none", "None"], ["day", "Past day"], ["week", "Past week"], ["all", "All"]];

export const priorityTitle = (p: string) => (p === "none" ? "No priority" : p[0].toUpperCase() + p.slice(1));
export const assigneeTitle = (a: string | undefined) =>
  a === undefined ? "No one" : a === ME ? "You" : a === "" ? "Claude" : a.startsWith("/") ? a : `${a} agent`;

export const defaultOptions = (): ViewOptions => ({
  layout: "board", group: "status", order: "manual", shown: properties.map((p) => p[0]),
  showEmptyGroups: true, completed: "all", showCanceled: false,
});

/** Linear's standard views. Fixed ids, as the Mac app has them, so the tab picked is remembered. */
export const builtIn: SavedView[] = (
  [["All", {}], ["Active", { status: ["ready", "dev", "review"] }], ["Backlog", { status: ["backlog"] }],
    ["My tasks", { assignee: [ME] }], ["Agent tasks", { agent: ["yes"] }], ["Needs triage", { status: ["inbox"] }]] as [string, Record<string, string[]>][]
).map(([name, values], i) => ({ id: `7A5C0000-0000-4000-8000-00000000000${i + 1}`, name, filters: { values }, options: defaultOptions() }));

export function boardOf(p: Project): BoardState {
  const b = p.taskBoard;
  return { view: b?.view, filters: { values: { ...b?.filters?.values } }, options: { ...defaultOptions(), ...b?.options } };
}

/** What blocks what, worked out once per drawing so that 500 tasks stay quick. */
export function blockedIds(p: Project) {
  return new Set(p.tasks.filter(isOpen).flatMap((t) => (t.relations ?? []).filter((r) => r.kind === "blocks").map((r) => r.task)));
}

const byAgent = (t: Task) => !(t.source ?? "Added by you").startsWith("Added by");

export function valuesOf(field: string, t: Task, blocked: Set<string>): string[] {
  switch (field) {
    case "status": return [t.status];
    case "priority": return [t.priority ?? "none"];
    case "assignee": return [t.assignee ?? NONE];
    case "label": return t.labels?.length ? t.labels : [NONE];
    case "cycle": return [t.cycle ?? NONE];
    case "milestone": return [t.milestone ?? NONE];
    case "blocked": return [blocked.has(t.id) ? "yes" : "no"];
    default: return [byAgent(t) ? "yes" : "no"];
  }
}

export const allLabels = (p: Project) => [...new Set(p.tasks.flatMap((t) => t.labels ?? []))].sort((a, b) => a.localeCompare(b));
export const assignees = (p: Project) =>
  [...new Set(p.tasks.map((t) => t.assignee).filter((a): a is string => a !== undefined && a !== ME))].sort();

/** Every value a field can have in the project, in the order of groups and menus; "none" last. */
export function optionsOf(field: string, p: Project): string[] {
  switch (field) {
    case "status": return statuses.map((s) => s[0]);
    case "priority": return [...priorities].reverse();
    case "assignee": return [ME, ...assignees(p), NONE];
    case "label": return [...allLabels(p), NONE];
    case "cycle": return [...(p.cycles ?? []).map((c) => c.id), NONE];
    case "milestone": return [...(p.milestones ?? []).map((m) => m.id), NONE];
    default: return ["yes", "no"];
  }
}

export function titleOf(field: string, value: string, p: Project): string {
  switch (field) {
    case "status": return statuses.find((s) => s[0] === value)?.[1] ?? value;
    case "priority": return priorityTitle(value);
    case "assignee": return value === NONE ? "No assignee" : assigneeTitle(value);
    case "label": return value === NONE ? "No label" : value;
    case "cycle": return value === NONE ? "No cycle" : (p.cycles?.find((c) => c.id === value)?.name ?? "Removed cycle");
    case "milestone": return value === NONE ? "No milestone" : (p.milestones?.find((m) => m.id === value)?.name ?? "Removed milestone");
    case "blocked": return value === "yes" ? "Blocked" : "Not blocked";
    default: return value === "yes" ? "Filed by an agent" : "Added by you";
  }
}

/** When it was last moved to done or canceled, from its activity. */
function closedAt(t: Task) {
  const line = [...(t.activity ?? [])].reverse()
    .find((a) => a.what.startsWith("moved from") || a.what === "declined" || a.what.startsWith("marked as duplicate"));
  return Date.parse(line?.date ?? t.updatedAt ?? "") || 0;
}

export interface Group {
  field: string;
  value: string;
  title: string;
  tasks: Task[];
}

export function groupBy(p: Project, list: Task[], field: string, blocked: Set<string>, empty = false, kept: string[] = [], hidden = ""): Group[] {
  const allowed = (v: string) => (!kept.length || kept.includes(v)) && v !== hidden;
  const members = new Map<string, Task[]>();
  for (const t of list) for (const v of valuesOf(field, t, blocked)) (members.get(v) ?? members.set(v, []).get(v)!).push(t);
  const order = optionsOf(field, p).filter(allowed);
  // A value no longer in the project (a removed cycle) goes before "none".
  for (const v of members.keys()) if (!order.includes(v) && allowed(v)) order.splice(Math.max(order.length - 1, 0), 0, v);
  return order
    .map((value) => ({ field, value, title: titleOf(field, value, p), tasks: members.get(value) ?? [] }))
    .filter((g) => empty || g.tasks.length);
}

/** What the board shows: filtered, searched, in order, grouped. */
export function arranged(p: Project, state: BoardState, query: string, blocked: Set<string>, now = Date.now()): Group[] {
  const o = state.options;
  const q = query.trim().toLowerCase();
  const window = { none: -1, day: 86_400_000, week: 7 * 86_400_000 }[o.completed] ?? Infinity;
  const filters = Object.entries(state.filters.values).filter(([k, v]) => v.length && fields.some((f) => f[0] === k));
  const shown = p.tasks.filter((t) =>
    (o.showCanceled || t.status !== "canceled") &&
    (isOpen(t) || (window >= 0 && now - closedAt(t) <= window)) &&
    filters.every(([k, kept]) => valuesOf(k, t, blocked).some((v) => kept.includes(v))) &&
    (!q || [ref(p, t), t.title, t.detail ?? "", ...(t.labels ?? [])].some((s) => s.toLowerCase().includes(q))));
  // Array.sort is stable: equal tasks keep the manual order.
  const rank = (t: Task) => 4 - priorities.indexOf(t.priority ?? "none");
  const time = (s?: string, none = 0) => (s ? Date.parse(s) : none);
  const by: Record<string, (a: Task, b: Task) => number> = {
    priority: (a, b) => rank(a) - rank(b),
    created: (a, b) => time(b.createdAt) - time(a.createdAt),
    updated: (a, b) => time(b.updatedAt) - time(a.updatedAt),
    due: (a, b) => time(a.dueDate, 8.64e15) - time(b.dueDate, 8.64e15),
  };
  if (by[o.order]) shown.sort(by[o.order]);
  return groupBy(p, shown, o.group, blocked, o.showEmptyGroups, state.filters.values[o.group], o.group === "status" && !o.showCanceled ? "canceled" : "");
}

/** "arc-12-fix-the-login-page", as Linear names a task's branch. */
export function branchName(p: Project, t: Task) {
  let slug = "";
  for (const w of t.title.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase().split(/[^a-z0-9]+/).filter(Boolean)) {
    if (slug.length + w.length >= 40) break;
    slug += (slug ? "-" : "") + w;
  }
  return [ref(p, t).toLowerCase(), slug].filter(Boolean).join("-");
}

// MARK: dates

/** The local day of an ISO date, as a date field wants it. */
export function dayOf(iso: string | undefined | Date): string {
  if (!iso) return "";
  const d = new Date(iso);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}
export const shortDay = (iso: string) => new Date(iso).toLocaleDateString(undefined, { month: "short", day: "numeric" });
export function inDays(days: number) {
  const d = new Date();
  d.setDate(d.getDate() + days);
  return dayOf(d);
}
/** Days from today to the due date: negative when overdue. */
export const daysUntil = (iso: string) => Math.round((Date.parse(dayOf(iso)) - Date.parse(dayOf(new Date()))) / 86_400_000);

// MARK: cycles

export const tasksIn = (p: Project, key: "cycle" | "milestone", id: string) => p.tasks.filter((t) => t[key] === id);

export function progress(tasks: Task[]) {
  const counted = tasks.filter((t) => t.status !== "canceled");
  const done = counted.filter((t) => t.status === "done");
  const points = (list: Task[]) => list.reduce((n, t) => n + (t.estimate ?? 0), 0);
  return { done: done.length, total: counted.length, donePoints: points(done), totalPoints: points(counted) };
}

/** A dated cycle is finished once its end day has passed; an undated one when it has tasks and all are closed. */
export function finished(p: Project, c: Cycle) {
  if (c.record) return true;
  if (c.start && c.end) return dayOf(new Date()) > dayOf(c.end);
  const list = tasksIn(p, "cycle", c.id);
  return list.length > 0 && !list.some(isOpen);
}
export const activeCycle = (p: Project) => p.cycles?.find((c) => !finished(p, c));
/** What "Start the whole wave" sends: every Ready task of the cycle that no open task blocks. */
export const startable = (p: Project, c: Cycle, blocked: Set<string>) =>
  tasksIn(p, "cycle", c.id).filter((t) => t.status === "ready" && !blocked.has(t.id));
