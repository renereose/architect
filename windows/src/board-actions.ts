/** What the board does to tasks, and its property menus (Tasks/TaskMenus.swift and TaskActions.swift). */
import { app } from "./app";
import { type Item, question, quickMenu, toast } from "./board-menu";
import { ME, NONE, allLabels, assigneeTitle, assignees, branchName, estimates, inDays, priorityTitle, shortDay, dayOf } from "./board-rules";
import { type Project, type Task, canSend, isOpen, priorities, ref, statuses } from "./model";
import { confirm, count } from "./ui";

export const project = (id: string) => app.projects().find((p) => p.id === id)!;
const tasksOf = (pid: string, ids: string[]) => project(pid).tasks.filter((t) => ids.includes(t.id));
const what = (pid: string, ids: string[]) => (ids.length === 1 ? ref(project(pid), tasksOf(pid, ids)[0]) : count(ids.length, "task"));

const undoToast = (pid: string, text: string) => toast(text, () => app.change("undo_tasks", { project: pid }));

/** One change to the fields of many tasks. */
export async function setFields(pid: string, ids: string[], fields: Record<string, string>) {
  const done = await app.change("edit_tasks", { project: pid, ids, fields });
  if (done !== undefined && ids.length > 1) undoToast(pid, `Changed ${count(ids.length, "task")}`);
  return done;
}

/** Moves tasks to a column, asking first when that would close a parent with open sub-tasks. */
export async function move(pid: string, ids: string[], status: string, before: string | null = null) {
  if (!ids.length) return;
  if (status === "done") {
    const subs = project(pid).tasks.filter((t) => t.parent && ids.includes(t.parent) && isOpen(t) && !ids.includes(t.id));
    if (subs.length) {
      const only = ids.length === 1 ? "Only this task" : "Only these tasks";
      const answer = await question(`${count(subs.length, "open sub-task")}`,
        "Sub-tasks that are not done or canceled stay open unless you close them too.", ["Close sub-tasks too", only]);
      if (!answer) return;
      if (answer.button !== only) ids = [...ids, ...subs.map((t) => t.id)];
    }
  }
  const done = await app.change("place_tasks", { project: pid, ids, status, before: ids.includes(before ?? "") ? null : before });
  if (done !== undefined && ids.length > 1) undoToast(pid, `Moved ${count(ids.length, "task")}`);
}

export async function remove(pid: string, ids: string[]) {
  if (!ids.length) return false;
  const title = ids.length === 1 ? `Delete ${what(pid, ids)}?` : `Delete ${ids.length} tasks?`;
  if (!(await confirm(title, "Their descriptions and history go too. Only the Undo shown right afterwards brings them back.", "Delete"))) return false;
  if ((await app.change("delete_tasks", { project: pid, ids })) === undefined) return false;
  undoToast(pid, `Deleted ${count(ids.length, "task")}`);
  return true;
}

export const accept = (pid: string, ids: string[], status: string) =>
  setFields(pid, tasksOf(pid, ids).filter((t) => t.status === "inbox").map((t) => t.id), { status });

export async function decline(pid: string, ids: string[]) {
  const answer = await question("Decline this task?", "It moves to Canceled. The reason is kept in its activity.", ["Decline"], "");
  if (answer) await setFields(pid, ids, { status: "canceled", reason: answer.text });
}

export const pickDuplicate = (pid: string, id: string) =>
  pickTask(project(pid), "Duplicate of", (t) => t.id !== id, (other) => app.change("link_task", { project: pid, id, other, kind: "duplicateOf" }));

/** Picks another task of the project by id or title: for a parent, a relation or "Duplicate of". */
export function pickTask(p: Project, title: string, allowed: (t: Task) => boolean, pick: (id: string) => unknown) {
  quickMenu(title, (typed) => {
    const q = typed.toLowerCase();
    return p.tasks
      .filter((t) => allowed(t) && `${ref(p, t)} ${t.title}`.toLowerCase().includes(q))
      .slice(0, 100)
      .map((t) => ({ title: `${ref(p, t)} ${t.title}`, detail: statuses.find((s) => s[0] === t.status)?.[1], always: true, run: () => pick(t.id) }));
  });
}

/** Sends each to dev, one after the other; app.send asks about blockers and the connection itself. */
export async function sendAll(pid: string, ids: string[]) {
  for (const id of ids) {
    const p = project(pid);
    const t = p.tasks.find((x) => x.id === id);
    if (!t || !canSend(t)) continue;
    await app.send(p, t);
    // Not sent (the owner said no): don't ask again for each of the rest.
    const after = project(pid).tasks.find((x) => x.id === id);
    if (after && canSend(after)) return;
  }
}

export function copy(text: string) {
  navigator.clipboard.writeText(text).then(() => toast(`Copied ${text.split("\n")[0]}`), () => toast("Could not copy."));
}
export const copyIds = (pid: string, ids: string[]) => copy(tasksOf(pid, ids).map((t) => ref(project(pid), t)).join(", "));
export const copyBranches = (pid: string, ids: string[]) => copy(tasksOf(pid, ids).map((t) => branchName(project(pid), t)).join("\n"));

export type Kind = "status" | "priority" | "labels" | "assignee" | "estimate" | "dueDate";
export const kinds: [Kind, string, string][] = [
  ["status", "Set status…", "S"], ["priority", "Set priority…", "P"], ["labels", "Set labels…", "L"],
  ["assignee", "Assign…", "A"], ["estimate", "Set estimate…", "E"], ["dueDate", "Set due date…", "Shift+D"],
];

export function propertyMenu(pid: string, ids: string[], kind: Kind, at?: { x: number; y: number }) {
  if (!ids.length) return;
  const titles = { status: "Status of", priority: "Priority of", labels: "Labels of", assignee: "Assign", estimate: "Estimate of", dueDate: "Due date of" };
  quickMenu(`${titles[kind]} ${what(pid, ids)}`, (typed) => {
    const tasks = tasksOf(pid, ids);
    const all = (test: (t: Task) => boolean) => tasks.length > 0 && tasks.every(test);
    const set = (title: string, fields: Record<string, string>, checked: boolean, more: Partial<Item> = {}): Item =>
      ({ title, checked, run: () => setFields(pid, ids, fields), ...more });
    switch (kind) {
      case "status":
        return statuses.map(([s, title]) => ({ title, checked: all((t) => t.status === s), run: () => move(pid, ids, s) }));
      case "priority":
        return [...priorities].reverse().map((v) => set(priorityTitle(v), { priority: v }, all((t) => (t.priority ?? "none") === v)));
      case "labels": {
        const known = allLabels(project(pid));
        const items = known.map((l) => {
          const on = all((t) => !!t.labels?.includes(l));
          return set(l, on ? { removeLabel: l } : { addLabel: l }, on, { keepsOpen: true });
        });
        const added = typed.split(",")[0].trim();
        if (added && !known.some((l) => l.toLowerCase() === added.toLowerCase())) {
          items.unshift(set(`Add label “${added}”`, { addLabel: added }, false, { keepsOpen: true, always: true }));
        }
        return items;
      }
      case "assignee": {
        const named = [NONE, ME, "", ...assignees(project(pid)).filter(Boolean)];
        const items = named.map((a) => set(a === "" ? "Claude, no command" : assigneeTitle(a === NONE ? undefined : a), { assignee: a }, all((t) => (t.assignee ?? NONE) === a)));
        if (/^\/?\w[\w.:-]*$/.test(typed) && !named.includes(typed)) items.push(set(`Assign to ${assigneeTitle(typed)}`, { assignee: typed }, false, { always: true }));
        return items;
      }
      case "estimate":
        return [0, ...estimates].map((e) => set(e ? count(e, "point") : "No estimate", { estimate: e ? String(e) : "" }, all((t) => (t.estimate ?? 0) === e)));
      case "dueDate": {
        const today = new Date();
        const month = new Date(today.getFullYear(), today.getMonth() + 1, Math.min(today.getDate(), new Date(today.getFullYear(), today.getMonth() + 2, 0).getDate()));
        const presets: [string, string][] = [["Today", inDays(0)], ["Tomorrow", inDays(1)], ["End of this week", inDays((5 - today.getDay() + 7) % 7)],
          ["In one week", inDays(7)], ["In two weeks", inDays(14)], ["In one month", dayOf(month)]];
        const items = presets.map(([title, day]) =>
          set(title, { dueDate: day }, all((t) => dayOf(t.dueDate) === day), { detail: shortDay(`${day}T00:00`) }));
        items.push(set("No due date", { dueDate: "" }, all((t) => !t.dueDate)));
        // ponytail: a typed date is YYYY-MM-DD only; the Mac app also reads words such as "next friday".
        if (/^\d{4}-\d\d-\d\d$/.test(typed)) items.unshift(set(`On ${typed}`, { dueDate: typed }, false, { always: true }));
        return items;
      }
    }
  }, at);
}

/** Ctrl+K and the right-click menu: everything that acts on the tasks. */
export function actionsMenu(pid: string, ids: string[], openTask: (id: string) => unknown, at?: { x: number; y: number }) {
  if (!ids.length) return;
  quickMenu(`Actions for ${what(pid, ids)}`, () => {
    const tasks = tasksOf(pid, ids);
    const items: Item[] = [];
    if (tasks.length === 1) items.push({ title: "Open", detail: "Enter", run: () => openTask(ids[0]) });
    if (tasks.some(canSend)) items.push({ title: "Send to Dev", run: () => sendAll(pid, ids) });
    if (tasks.some((t) => t.status === "inbox")) {
      items.push({ title: "Accept into Backlog", run: () => accept(pid, ids, "backlog") },
        { title: "Accept into Ready", run: () => accept(pid, ids, "ready") },
        { title: "Decline…", run: () => decline(pid, ids) });
      if (tasks.length === 1) items.push({ title: "Duplicate of…", keepsOpen: false, run: () => pickDuplicate(pid, ids[0]) });
    }
    const session = tasks.length === 1 ? tasks[0].session : undefined;
    if (session && app.hasTerminal(session.id)) items.push({ title: "Show terminal", run: () => app.showTerminal(session.id) });
    items.push(...kinds.map(([kind, title, keys]) => ({ title, detail: keys, run: () => propertyMenu(pid, ids, kind, at) })),
      { title: "Copy task ID", detail: "Ctrl+.", run: () => copyIds(pid, ids) },
      { title: "Copy branch name", detail: "Ctrl+Shift+.", run: () => copyBranches(pid, ids) },
      { title: "Delete…", detail: "Ctrl+Del", run: () => remove(pid, ids) });
    return items;
  }, at);
}
