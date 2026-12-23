/** The task in full, in the #task dialog; a new one is a draft in the same dialog until Save. */
import { type App, app } from "./app";
import { decline, move, pickDuplicate, pickTask, project, remove } from "./board-actions";
import { markdown } from "./board-markdown";
import { quickMenu } from "./board-menu";
import { ME, NONE, allLabels, assigneeTitle, assignees, dayOf, estimates, priorityTitle } from "./board-rules";
import { type Project, type Task, blockers, canSend, priorities, ref, statuses } from "./model";
import { icon } from "./icons";
import { button, count, element, find, iconButton } from "./ui";

export type Actions = Pick<App, "change" | "send" | "showTerminal" | "hasTerminal">;

const dialog = find<HTMLDialogElement>("#task");
const form = dialog.querySelector("form")!;
const more = find("#task-more");
const preview = find("#task-preview");
const editing = find<HTMLButtonElement>("#task-edit");
const showing = find<HTMLButtonElement>("#task-show");
const triage = find("#task-triage");
const history = find("#task-history");
const back = find<HTMLButtonElement>("#task-back");
back.prepend(icon("left"));
find("#task-delete").append(icon("trash"));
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
  editing.setAttribute("aria-pressed", String(!on));
  showing.setAttribute("aria-pressed", String(on));
  if (on) preview.replaceChildren(detail.value.trim() ? markdown(detail.value) : element("p", "No description.", "fact"));
}
editing.onclick = () => {
  showPreview(false);
  input("detail").focus();
};
showing.onclick = () => showPreview(true);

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
    parentButton.textContent = parent ? `${ref(p, parent)} ${parent.title}` : "Set parent";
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

  // Back keeps what was typed, as on the Mac; a draft is given up. Escape closes without saving.
  back.title = t ? "Save and go back to the board" : "Discard (Esc)";
  back.onclick = () => (t ? leave() : dialog.close());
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
    if (!t) return [more, triage, history].forEach((e) => e.replaceChildren());
    const now = project(pid);
    const task = now.tasks.find((o) => o.id === t.id);
    if (!task) return dialog.close();
    const parts = details(now, task, actions, extra, leave);
    triage.replaceChildren(...parts.triage);
    more.replaceChildren(...parts.side);
    history.replaceChildren(...parts.history);
  };
  extra();
  dialog.showModal();
  if (!t) input("title").focus();
}

const linkKinds: [string, string][] = [["blocks", "Blocks"], ["blockedBy", "Blocked by"], ["related", "Related"], ["duplicateOf", "Duplicate of"]];

/** Triage, relations, sub-tasks and history. These write at once, as the Mac app's properties do. */
function details(p: Project, t: Task, actions: Actions, redraw: () => void, leave: (then: (id: string) => unknown) => void) {
  const out: HTMLElement[] = [];
  const top: HTMLElement[] = [];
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
    const name = button("", () => open(other.id), "link");
    name.append(element("span", ref(p, other), "tsk-id"), element("span", other.title));
    name.title = `Open ${ref(p, other)}`;
    if (kind) row.append(element("small", kind));
    row.append(name);
    if (unlink) row.append(iconButton("close", `Remove the link to ${ref(p, other)}`, () => link(other.id, "")));
    return row;
  };
  const section = (title: string, ...rows: HTMLElement[]) => {
    const box = element("section", "", "task-section");
    box.append(element("h4", title), ...rows);
    out.push(box);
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
    top.push(bar);
  }

  const relations: HTMLElement[] = [];
  for (const r of t.relations ?? []) {
    const other = p.tasks.find((o) => o.id === r.task);
    if (other) relations.push(taskRow({ blocks: "Blocks", related: "Related" }[r.kind] ?? "Duplicate of", other, true));
  }
  for (const other of p.tasks) {
    for (const r of other.relations ?? []) {
      if (r.task === t.id && other.id !== t.id) relations.push(taskRow({ blocks: "Blocked by", related: "Related" }[r.kind] ?? "Duplicated by", other, true));
    }
  }
  const add = button("Add relation", () =>
    quickMenu("Add relation", () => linkKinds.map(([kind, title]) => ({
      title: `${title}…`,
      run: () => pickTask(project(p.id), title, (o) => o.id !== t.id, (other) => link(other, kind)),
    }))), "link");
  add.append(icon("down"));
  section("Relations", ...relations, add, ...blockers(p, t).map((b) => element("p", `Blocked by ${ref(p, b)} ${b.title}`, "fact blocked")));

  const subs = p.tasks.filter((o) => o.parent === t.id);
  const counted = subs.filter((s) => s.status !== "canceled");
  section(subs.length ? `Sub-tasks ${counted.filter((s) => s.status === "done").length}/${counted.length}` : "Sub-tasks",
    ...subs.map((s) => {
      const row = taskRow("", s, false);
      row.prepend(Object.assign(element("i", "", `tsk-dot ${s.status}`), { title: statuses.find((x) => x[0] === s.status)?.[1] ?? "" }));
      return row;
    }),
    button("Add sub-task", () => leave(() => openEditor(project(p.id), null, actions, { parent: t.id })), "link"));

  const session = t.session;
  if (session && actions.hasTerminal(session.id)) {
    out.push(button("Go to its terminal", () => (dialog.close(), actions.showTerminal(session.id))));
  }
  const facts = element("div", "", "task-facts");
  if (t.createdAt) facts.append(element("p", `Created ${new Date(t.createdAt).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" })}`, "fact"));
  facts.append(element("p", t.source ?? "Added by you", "fact"));
  out.push(facts);

  const entries = [...(t.activity ?? [])].map((a) => {
    const row = element("div", "", a.comment ? "task-entry said" : "task-entry");
    const line = element("p");
    line.append(element("strong", a.who), ` ${a.what}`);
    const when = element("small", new Date(a.date).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" }));
    row.append(line, when);
    if (a.comment) row.append(element("p", a.comment, "comment"));
    return row;
  });
  const comment = element("input");
  comment.placeholder = "Leave a comment…";
  comment.setAttribute("aria-label", "Comment");
  const send = async () => {
    const text = comment.value.trim();
    if (!text) return;
    if ((await app.change("comment_task", { project: p.id, id: t.id, comment: text })) === undefined) return;
    comment.value = "";
    const row = element("div", "", "task-entry said");
    const line = element("p");
    line.append(element("strong", "you"), " commented");
    row.append(line, element("small", "now"), element("p", text, "comment"));
    write.before(row);
  };
  comment.onkeydown = (e) => {
    if (e.key !== "Enter" || e.isComposing || e.ctrlKey || e.metaKey) return;
    e.preventDefault(); // not the form's Save
    send();
  };
  const write = element("div", "", "task-write");
  write.append(comment, button("Comment", send));
  return { triage: top, side: out, history: [element("h4", "Activity"), ...entries, write] };
}
