/** The task in full, in the #task dialog; a new one is a draft in the same dialog until Save. */
import { type App, app } from "./app";
import { decline, move, pickDuplicate, pickTask, project, remove } from "./board-actions";
import { markdown } from "./board-markdown";
import { quickMenu } from "./board-menu";
import { ME, NONE, allLabels, assigneeTitle, assignees, dayOf, estimates, priorityTitle } from "./board-rules";
import { type Project, type Task, blockers, canSend, priorities, ref, statuses } from "./model";
import { button, count, element, find } from "./ui";

export type Actions = Pick<App, "change" | "send" | "showTerminal" | "hasTerminal">;

const dialog = find<HTMLDialogElement>("#task");
const form = dialog.querySelector("form")!;
const more = find("#task-more");
const preview = find("#task-preview");
const toggle = find<HTMLButtonElement>("#task-toggle");
const parentButton = find<HTMLButtonElement>("#task-parent");
const suggestions = find("#task-labels");
const names = ["title", "detail", "status", "priority", "assignee", "estimate", "dueDate", "parent", "cycle", "milestone", "labels"] as const;
const input = (name: string) => form.elements.namedItem(name) as HTMLInputElement;

function option(value: string, title: string) {
  const o = element("option", title);
  o.value = value;
  return o;
}
input("status").append(...statuses.map(([value, title]) => option(value, title)));
input("priority").append(...priorities.map((p) => option(p, priorityTitle(p))));
input("estimate").append(option("", "None"), ...estimates.map((e) => option(String(e), count(e, "point"))));

function showPreview(on: boolean) {
  const detail = input("detail");
  preview.hidden = !on;
  detail.hidden = on;
  toggle.textContent = on ? "Edit" : "Preview";
  if (on) preview.replaceChildren(detail.value.trim() ? markdown(detail.value) : element("p", "No description.", "fact"));
}
toggle.onclick = () => {
  showPreview(!!preview.hidden);
  if (preview.hidden) input("detail").focus();
};

/** Opens the task in the editor, or an empty one with `preset` for a new task. */
export function openEditor(p: Project, t: Task | null, actions: Actions, preset: Record<string, string> = {}) {
  if (dialog.open) return;
  const pid = p.id;
  const assignee = t ? (t.assignee ?? NONE) : (preset.assignee ?? NONE);
  const was: Record<string, string> = {
    title: t?.title ?? "",
    detail: t?.detail ?? "",
    status: t?.status ?? preset.status ?? "backlog",
    priority: t?.priority ?? preset.priority ?? "none",
    assignee,
    estimate: String(t?.estimate ?? ""),
    dueDate: dayOf(t?.dueDate),
    parent: t?.parent ?? preset.parent ?? "",
    cycle: t?.cycle ?? preset.cycle ?? "",
    milestone: t?.milestone ?? preset.milestone ?? "",
    labels: t ? (t.labels ?? []).join(", ") : (preset.labels ?? ""),
  };
  const select = (name: string, options: [string, string][]) => input(name).replaceChildren(...options.map(([v, title]) => option(v, title)));
  const known = [NONE, ME, "", ...new Set([...assignees(p).filter(Boolean), ...(assignee === NONE || assignee === ME || !assignee ? [] : [assignee])])];
  select("assignee", known.map((a) => [a, a === "" ? "Claude, no command" : assigneeTitle(a === NONE ? undefined : a)]));
  select("cycle", [["", "None"], ...(p.cycles ?? []).map((c): [string, string] => [c.id, c.name])]);
  select("milestone", [["", "None"], ...(p.milestones ?? []).map((m): [string, string] => [m.id, m.name])]);
  for (const name of names) input(name).value = was[name];

  const showParent = () => {
    const parent = project(pid).tasks.find((o) => o.id === input("parent").value);
    parentButton.textContent = parent ? `${ref(p, parent)} ${parent.title}` : "Set parent…";
  };
  showParent();
  parentButton.onclick = () => {
    const now = project(pid);
    const under = (id: string | undefined, seen = new Set<string>()): boolean => // whether `id` is this task or one of its sub-tasks
      !!t && !!id && !seen.has(id) && (id === t.id || under(now.tasks.find((o) => o.id === id)?.parent, seen.add(id)));
    pickTask(now, "Parent task", (o) => !under(o.id), (id) => ((input("parent").value = id), showParent()));
    if (input("parent").value) {
      const clear = button("Remove the parent", () => ((input("parent").value = ""), showParent(), document.querySelector<HTMLDialogElement>(".tsk-menu")?.close()));
      document.querySelector(".tsk-menu")?.append(clear);
    }
  };

  const suggest = () => {
    const used = input("labels").value.split(",").map((l) => l.trim().toLowerCase());
    suggestions.replaceChildren(...allLabels(project(pid)).filter((l) => !used.includes(l.toLowerCase())).slice(0, 12).map((l) =>
      button(`+ ${l}`, () => {
        input("labels").value = [...input("labels").value.split(",").map((x) => x.trim()).filter(Boolean), l].join(", ");
        suggest();
      })));
  };
  input("labels").oninput = suggest;
  suggest();
  showPreview(!!t?.detail);
  find("#task-title").textContent = t ? ref(p, t) : "New task";

  // Only what was changed here, so that what an agent changed meanwhile stays.
  const changed = () => Object.fromEntries(names.filter((n) => (t ? input(n).value !== was[n] : n === "assignee" || input(n).value !== "")).map((n) => [n, input(n).value]));
  const save = async () => {
    const fields = changed();
    if (!t) return actions.change<string>("add_task", { project: pid, fields });
    if (!Object.keys(fields).length) return t.id;
    return (await actions.change("edit_tasks", { project: pid, ids: [t.id], fields })) === undefined ? undefined : t.id;
  };
  /** Saves, closes, then does something else; stays open when the save fails. */
  const leave = async (then: (id: string) => unknown = () => {}) => {
    if (!form.reportValidity()) return;
    const id = await save();
    if (id === undefined) return;
    dialog.close();
    await then(id as string);
  };

  const del = find<HTMLButtonElement>("#task-delete");
  const send = find<HTMLButtonElement>("#task-send");
  del.hidden = !t;
  send.hidden = !!t && !canSend(t);
  send.textContent = t ? "Send to Dev" : "Create and Send to Dev";
  del.onclick = async () => {
    if (await remove(pid, [t!.id])) dialog.close();
  };
  send.onclick = () =>
    leave((id) => {
      const now = project(pid);
      const task = now.tasks.find((o) => o.id === id);
      if (task) actions.send(now, task);
    });
  find<HTMLButtonElement>("#task-save").textContent = t ? "Save" : "Create";
  form.onsubmit = (e) => {
    e.preventDefault();
    leave();
  };
  form.onkeydown = (e) => {
    if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) {
      e.preventDefault();
      if (e.shiftKey && !send.hidden) send.click();
      else leave();
    }
  };

  const extra = () => {
    if (!t) return more.replaceChildren();
    const now = project(pid);
    const task = now.tasks.find((o) => o.id === t.id);
    if (!task) return dialog.close();
    more.replaceChildren(...details(now, task, actions, extra, leave));
  };
  extra();
  dialog.showModal();
  if (!t) input("title").focus();
}

const linkKinds: [string, string][] = [["blocks", "Blocks"], ["blockedBy", "Blocked by"], ["related", "Related"], ["duplicateOf", "Duplicate of"]];

/** Triage, relations, sub-tasks and history. These write at once, as the Mac app's properties do. */
function details(p: Project, t: Task, actions: Actions, redraw: () => void, leave: (then: (id: string) => unknown) => void): HTMLElement[] {
  const out: HTMLElement[] = [];
  const open = (id: string) => leave(() => {
    const now = project(p.id);
    const other = now.tasks.find((o) => o.id === id);
    if (other) openEditor(now, other, actions);
  });
  const link = async (other: string, kind: string) => {
    await actions.change("link_task", { project: p.id, id: t.id, other, kind });
    redraw();
  };
  const taskRow = (kind: string, other: Task, unlink: boolean) => {
    const row = element("div", "", "tsk-link");
    const name = button(`${ref(p, other)} ${other.title}`, () => open(other.id));
    name.title = `Open ${ref(p, other)}`;
    row.append(element("small", kind), name);
    if (unlink) {
      const x = button("×", () => link(other.id, ""));
      x.setAttribute("aria-label", `Remove the link to ${ref(p, other)}`);
      row.append(x);
    }
    return row;
  };

  if (t.status === "inbox") {
    const bar = element("div", "", "tsk-triage");
    // What was typed is saved first.
    const then = (act: () => unknown) => () => leave(act);
    bar.append(element("span", "Filed by an agent. Triage it:"),
      button("Accept into Backlog", then(() => move(p.id, [t.id], "backlog"))),
      button("Accept into Ready", then(() => move(p.id, [t.id], "ready"))),
      button("Decline…", then(() => decline(p.id, [t.id]))),
      button("Duplicate of…", then(() => pickDuplicate(p.id, t.id))));
    out.push(bar);
  }

  out.push(element("h3", "Relations"));
  for (const r of t.relations ?? []) {
    const other = p.tasks.find((o) => o.id === r.task);
    if (other) out.push(taskRow({ blocks: "Blocks", related: "Related" }[r.kind] ?? "Duplicate of", other, true));
  }
  for (const other of p.tasks) {
    for (const r of other.relations ?? []) {
      if (r.task === t.id && other.id !== t.id) out.push(taskRow({ blocks: "Blocked by", related: "Related" }[r.kind] ?? "Duplicated by", other, true));
    }
  }
  out.push(button("Add relation…", () =>
    quickMenu("Add relation", () => linkKinds.map(([kind, title]) => ({
      title: `${title}…`,
      run: () => pickTask(project(p.id), title, (o) => o.id !== t.id, (other) => link(other, kind)),
    })))));

  const subs = p.tasks.filter((o) => o.parent === t.id);
  const counted = subs.filter((s) => s.status !== "canceled");
  out.push(element("h3", subs.length ? `Sub-tasks ${counted.filter((s) => s.status === "done").length}/${counted.length}` : "Sub-tasks"));
  out.push(...subs.map((s) => taskRow(statuses.find((x) => x[0] === s.status)?.[1] ?? "", s, false)));
  out.push(button("Add sub-task", () => leave(() => openEditor(project(p.id), null, actions, { parent: t.id }))));

  out.push(...blockers(p, t).map((b) => element("p", `Blocked by ${ref(p, b)} ${b.title}`, "fact blocked")));
  const session = t.session;
  if (session && actions.hasTerminal(session.id)) {
    out.push(button("Go to its terminal", () => (dialog.close(), actions.showTerminal(session.id))));
  }
  out.push(element("p", `${t.source ?? "Added by you"}${t.createdAt ? ` · created ${new Date(t.createdAt).toLocaleString()}` : ""}`, "fact"));

  const history = element("details");
  history.open = t.activity?.some((a) => a.comment) ?? false;
  const n = t.activity?.length ?? 0;
  history.append(element("summary", `Activity (${n} ${n === 1 ? "entry" : "entries"})`));
  for (const a of [...(t.activity ?? [])].reverse()) {
    history.append(element("p", `${new Date(a.date).toLocaleString()} · ${a.who} ${a.what}`, "fact"));
    if (a.comment) history.append(element("p", a.comment, "comment"));
  }
  const comment = element("input");
  comment.placeholder = "Leave a comment and press Enter";
  comment.setAttribute("aria-label", "Comment");
  comment.onkeydown = async (e) => {
    if (e.key !== "Enter" || e.isComposing || e.ctrlKey || e.metaKey) return;
    e.preventDefault(); // not the form's Save
    const text = comment.value.trim();
    if (!text) return;
    if ((await app.change("comment_task", { project: p.id, id: t.id, comment: text })) === undefined) return;
    comment.value = "";
    history.open = true;
    history.querySelector("summary")!.after(element("p", `you: ${text}`, "comment"));
  };
  out.push(history, comment);
  return out;
}
