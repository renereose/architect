/** Cycles and milestones: the strip above the board and their dialogs (Tasks/CycleStrip.swift and the sheets). */
import { app } from "./app";
import { project, sendAll } from "./board-actions";
import { question } from "./board-menu";
import { activeCycle, blockedIds, dayOf, finished, inDays, progress, shortDay, startable, tasksIn } from "./board-rules";
import { type Cycle, type Milestone, type Project, ref, statuses } from "./model";
import { button, confirm, count, element, iconButton } from "./ui";
import { popup } from "./code-ui";

type Page = "cycles" | "milestones" | { cycle: string };
let sheet: { dialog: HTMLDialogElement; pid: string; page: Page } | null = null;

const change = async (command: string, args: Record<string, unknown>) => {
  await app.change(command, args);
  refreshSheet(true);
};

function bar(done: number, total: number, label: string) {
  const e = element("progress");
  e.max = Math.max(total, 1);
  e.value = done;
  e.setAttribute("aria-label", label);
  return e;
}

/** The active cycle with its progress and "Start the whole wave", then the way into both dialogs. */
export function cycleStrip(p: Project): HTMLElement {
  const out = element("div", "", "tsk-strip");
  const c = activeCycle(p);
  if (c) {
    const blocked = blockedIds(p);
    const tasks = tasksIn(p, "cycle", c.id);
    const g = progress(tasks);
    const name = button(c.name, () => openSheet(p.id, { cycle: c.id }), "link tsk-cycle");
    name.title = "Open the cycle page";
    out.append(name, bar(g.done, g.total, `${c.name}: ${g.done} of ${g.total} done`),
      element("small", `${g.done}/${g.total}${g.totalPoints ? ` · ${g.donePoints}/${g.totalPoints} pts` : ""}`), ...when(c));
    const stuck = tasks.filter((t) => blocked.has(t.id) && t.status !== "done" && t.status !== "canceled").length;
    if (stuck) out.append(element("small", `${stuck} blocked`, "blocked"));
    const start = button("Start cycle", () => startWave(p.id, c.id), "primary");
    start.disabled = !startable(p, c, blocked).length;
    start.title = "Send every Ready task that nothing blocks to dev";
    out.append(start);
  }
  const more = iconButton("refresh", c ? "Cycles and milestones" : "No cycle running: plan cycles and milestones",
    (e) => popup(e, [["Cycles…", () => openSheet(p.id, "cycles")], ["Milestones…", () => openSheet(p.id, "milestones")]]));
  out.append(more);
  [...out.children].forEach((e, i) => ((e as HTMLElement).dataset.fk = `strip${i}`));
  return out;
}

function when(c: Cycle): HTMLElement[] {
  if (!c.start || !c.end) return [];
  if (dayOf(c.start) > dayOf(new Date())) return [element("small", `starts ${shortDay(c.start)}`)];
  const left = Math.max(0, Math.round((Date.parse(dayOf(c.end)) - Date.parse(dayOf(new Date()))) / 86_400_000) + 1);
  return [element("small", `${count(left, "day")} left`)];
}

export async function startWave(pid: string, id: string, title?: string) {
  const p = project(pid);
  const c = p.cycles?.find((x) => x.id === id);
  if (!c) return;
  const ready = startable(p, c, blockedIds(p));
  const text = ready.length
    ? `${count(ready.length, "terminal")} will open, one per Ready task that nothing blocks.`
    : "No Ready task here is free of blockers.";
  const ok = `Start ${count(ready.length, "terminal")}`;
  const answer = await question(title ?? `Start ${c.name}?`, text, ready.length ? [ok] : []);
  if (answer) await sendAll(pid, ready.map((t) => t.id));
}

/** The last task of an undated cycle closed: offer the one after it. */
const lastActive = new Map<string, string | undefined>();
export function offerNext(p: Project) {
  const now = activeCycle(p);
  const was = p.cycles?.find((c) => c.id === lastActive.get(p.id));
  lastActive.set(p.id, now?.id);
  if (was && now && was.id !== now.id && !was.start && finished(p, was)) startWave(p.id, now.id, `${was.name} is done. Start ${now.name}?`);
}

export function openSheet(pid: string, page: Page) {
  if (!sheet) {
    const dialog = element("dialog", "", "tsk-sheet");
    dialog.onclose = () => (dialog.remove(), (sheet = null));
    document.body.append(dialog);
    sheet = { dialog, pid, page };
  }
  Object.assign(sheet, { pid, page });
  refreshSheet(true);
  if (!sheet.dialog.open) sheet.dialog.showModal();
}

/** Draws the open dialog again, without taking a field from under the owner's hands. */
export function refreshSheet(own = false) {
  if (!sheet) return;
  const { dialog, pid, page } = sheet;
  const active = document.activeElement as HTMLElement | null;
  if (!own && active?.matches("input, select") && dialog.contains(active)) return;
  const p = app.projects().find((x) => x.id === pid);
  if (!p) return dialog.close();
  const fk = active && dialog.contains(active) ? active.dataset.fk : undefined;
  const scroll = dialog.scrollTop;
  dialog.replaceChildren(...(page === "cycles" ? cycles(p) : page === "milestones" ? milestones(p) : cyclePage(p, page.cycle)));
  dialog.scrollTop = scroll;
  if (fk) dialog.querySelector<HTMLElement>(`[data-fk="${fk}"]`)?.focus();
}

function head(title: string, ...buttons: HTMLElement[]) {
  const row = element("div", "", "row");
  row.append(element("h2", title), element("span", "", "space"), ...buttons, button("Done", () => sheet?.dialog.close(), "primary"));
  return row;
}

function field(label: string, value: string, type: string, key: string, save: (value: string) => unknown) {
  const wrap = element("label", label);
  const input = element("input");
  input.type = type;
  input.value = value;
  input.dataset.fk = key;
  input.onchange = () => save(input.value);
  wrap.append(input);
  return wrap;
}

function icon(text: string, label: string, key: string, action: () => unknown, disabled = false) {
  const b = button(text, action);
  b.title = label;
  b.setAttribute("aria-label", label);
  b.dataset.fk = key;
  b.disabled = disabled;
  return b;
}

async function deleteGroup(pid: string, kind: "cycle" | "milestone", id: string) {
  if (await confirm(`Delete this ${kind}?`, `Its tasks stay on the board and lose the ${kind}.`, "Delete")) {
    await change("delete_group", { project: pid, kind, id });
  }
}

function cycles(p: Project): HTMLElement[] {
  const pid = p.id;
  const all = p.cycles ?? [];
  const edit = (id: string | null, fields: Record<string, string>) => change("edit_group", { project: pid, kind: "cycle", id, fields });
  const length = Math.min(8, Math.max(1, p.cycleSettings?.weeks ?? 2));
  const rows = all.map((c, i) => {
    const row = element("section", "", "tsk-group");
    const top = element("div", "", "row");
    top.append(field("Name", c.name, "text", `${c.id}n`, (name) => edit(c.id, { name })),
      icon("↑", "Move up", `${c.id}u`, () => change("move_cycle", { project: pid, id: c.id, step: -1 }), i === 0),
      icon("↓", "Move down", `${c.id}d`, () => change("move_cycle", { project: pid, id: c.id, step: 1 }), i === all.length - 1),
      button("Open", () => openSheet(pid, { cycle: c.id })),
      button("Delete…", () => deleteGroup(pid, "cycle", c.id)));
    const dates = element("div", "", "row");
    const dated = !!(c.start && c.end);
    const box = element("label", "Dates", "tsk-check");
    const check = element("input");
    check.type = "checkbox";
    check.checked = dated;
    check.dataset.fk = `${c.id}c`;
    check.onchange = () => edit(c.id, check.checked ? { start: inDays(0), end: inDays(length * 7 - 1) } : { start: "", end: "" });
    box.prepend(check);
    dates.append(box);
    if (dated) {
      dates.append(field("Start", dayOf(c.start), "date", `${c.id}s`, (start) => start && edit(c.id, { start })),
        field("End", dayOf(c.end), "date", `${c.id}e`, (end) => end && edit(c.id, { end })));
    }
    dates.append(element("small", `${c.record ? "ended · " : ""}${count(tasksIn(p, "cycle", c.id).length, "task")}`));
    row.append(top, field("Goal", c.goal ?? "", "text", `${c.id}g`, (goal) => edit(c.id, { goal })), dates);
    return row;
  });

  const s = p.cycleSettings ?? {};
  const set = (fields: Record<string, unknown>) => change("set_cycle_settings", { project: pid, fields });
  const number = (label: string, key: string, value: number, min: number, max: number) => {
    const f = field(label, String(value), "number", key, (v) => set({ [key]: Math.min(max, Math.max(min, Math.round(Number(v)) || 0)) }));
    const input = f.querySelector("input")!;
    input.min = String(min);
    input.max = String(max);
    return f;
  };
  const day = element("label", "Starts on");
  const select = element("select");
  select.dataset.fk = "startWeekday";
  for (let d = 1; d <= 7; d++) {
    const o = element("option", new Date(2026, 2, d).toLocaleDateString(undefined, { weekday: "long" })); // 1 March 2026 is a Sunday
    o.value = String(d);
    select.append(o);
  }
  select.value = String(s.startWeekday ?? 2);
  select.onchange = () => set({ startWeekday: Number(select.value) });
  day.append(select);
  const auto = element("label", "Put newly accepted tasks into the active cycle", "tsk-check");
  const check = element("input");
  check.type = "checkbox";
  check.checked = s.autoAdd ?? false;
  check.dataset.fk = "autoAdd";
  check.onchange = () => set({ autoAdd: check.checked });
  auto.prepend(check);
  const settings = element("div", "", "row");
  settings.append(number("Length in weeks", "weeks", length, 1, 8), day, number("Days between cycles", "cooldownDays", s.cooldownDays ?? 0, 0, 28),
    number("Upcoming cycles kept", "ahead", s.ahead ?? 0, 0, 6));

  const add = button("Add cycle", () => edit(null, {}));
  add.dataset.fk = "add";
  return [
    head("Cycles", add),
    element("p", "Without dates a cycle is a wave: it ends when all its tasks are closed. With dates it is a sprint and ends on its last day.", "fact"),
    ...(rows.length ? rows : [element("p", "No cycles yet.", "fact")]),
    element("h3", "Settings for dated cycles"), settings, auto,
    element("p", "A dated cycle ends after its last day: its unfinished tasks move to the next cycle.", "fact"),
  ];
}

function milestones(p: Project): HTMLElement[] {
  const pid = p.id;
  const edit = (id: string | null, fields: Record<string, string>) => change("edit_group", { project: pid, kind: "milestone", id, fields });
  const rows = (p.milestones ?? []).map((m: Milestone) => {
    const row = element("section", "", "tsk-group");
    const top = element("div", "", "row");
    top.append(field("Name", m.name, "text", `${m.id}n`, (name) => edit(m.id, { name })),
      field("Target date", dayOf(m.target), "date", `${m.id}t`, (target) => edit(m.id, { target })),
      button("Delete…", () => deleteGroup(pid, "milestone", m.id)));
    const g = progress(tasksIn(p, "milestone", m.id));
    row.append(top, field("Description", m.detail ?? "", "text", `${m.id}g`, (detail) => edit(m.id, { detail })),
      element("small", `${g.done} of ${g.total} tasks`), bar(g.done, g.total, "Tasks done"),
      element("small", `${g.donePoints} of ${g.totalPoints} points`), bar(g.donePoints, g.totalPoints, "Points done"));
    return row;
  });
  const add = button("Add milestone", () => edit(null, {}));
  add.dataset.fk = "add";
  return [head("Milestones", add), ...(rows.length ? rows : [element("p", "No milestones yet.", "fact")])];
}

/** One cycle: goal, dates, progress, its record once it ended and its tasks by status. */
function cyclePage(p: Project, id: string): HTMLElement[] {
  const c = p.cycles?.find((x) => x.id === id);
  if (!c) return [head("This cycle was deleted.")];
  const blocked = blockedIds(p);
  const tasks = tasksIn(p, "cycle", c.id);
  const g = progress(tasks);
  const out: HTMLElement[] = [head(c.name, button("All cycles", () => openSheet(p.id, "cycles")))];
  if (c.goal) out.push(element("p", c.goal));
  if (c.start && c.end) out.push(element("p", `${shortDay(c.start)} to ${shortDay(c.end)}`, "fact"), ...when(c));
  out.push(element("p", `${g.done} of ${g.total} done${g.totalPoints ? ` · ${g.donePoints} of ${g.totalPoints} points` : ""}`, "fact"),
    bar(g.done, g.total, "Tasks done"));
  if (c.record) {
    const r = c.record;
    out.push(element("p", `Planned ${r.planned} · Added later ${r.added} · Completed ${r.completed} · Rolled over ${r.rolledOver}`));
  }
  for (const [status, title] of statuses) {
    const group = tasks.filter((t) => t.status === status);
    if (!group.length) continue;
    out.push(element("h3", `${title} · ${group.length}`),
      ...group.map((t) => element("p", `${ref(p, t)} ${t.title}${blocked.has(t.id) ? " · blocked" : ""}${t.estimate ? ` · ${t.estimate}` : ""}`, "tsk-line")));
  }
  if (!tasks.length) out.push(element("p", "No tasks in this cycle.", "fact"));
  return out;
}
