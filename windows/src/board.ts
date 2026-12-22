import { type App, type View, app } from "./app";
import { type Project, type Task, blockers, canSend, isOpen, priorities, ref, statuses } from "./model";
import { button, confirm, count, element, find } from "./ui";

type Actions = Pick<App, "change" | "send" | "showTerminal" | "hasTerminal">;

export const tasks: View = {
  show(p, host) {
    const left = host.querySelector(".board")?.scrollLeft ?? 0;
    host.replaceChildren(board(p, app));
    host.querySelector(".board")!.scrollLeft = left;
  },
};

let dragged: string | null = null;
export const isDragging = () => dragged !== null;

function board(p: Project, actions: Actions): HTMLElement {
  const columns = element("div", "", "board");
  for (const [status, title] of statuses) {
    const tasks = p.tasks.filter((t) => t.status === status);
    const column = element("section", "", "column");
    const head = element("h3", title);
    head.append(element("small", String(tasks.length)));
    column.append(head, ...tasks.map((t) => card(p, t, actions)));
    column.ondragover = (e) => {
      if (!dragged) return;
      e.preventDefault();
      column.classList.add("over");
    };
    column.ondragleave = () => column.classList.remove("over");
    column.ondrop = (e) => {
      e.preventDefault();
      column.classList.remove("over");
      if (!dragged) return;
      const before = (e.target as Element).closest<HTMLElement>(".card")?.dataset.key ?? null;
      const id = dragged;
      dragged = null;
      actions.change("place_task", { project: p.id, id, status, before });
    };
    columns.append(column);
  }
  return columns;
}

function card(p: Project, t: Task, actions: Actions) {
  const c = button("", () => editTask(p, t, actions), "card");
  c.dataset.key = t.id;
  c.draggable = true;
  c.ondragstart = (e) => {
    dragged = t.id;
    e.dataTransfer!.effectAllowed = "move";
    e.dataTransfer!.setData("text/plain", ref(p, t));
  };
  c.ondragend = () => (dragged = null);
  const marks = element("span", "", "marks");
  marks.append(element("span", ref(p, t)));
  if (t.priority && t.priority !== "none") marks.append(element("span", t.priority, `priority ${t.priority}`));
  if (isOpen(t) && blockers(p, t).length) marks.append(element("span", "blocked", "blocked"));
  marks.append(...(t.labels ?? []).map((l) => element("span", l, "label")));
  c.append(marks, element("span", t.title, "title"));
  return c;
}

const dialog = find<HTMLDialogElement>("#task");
const form = dialog.querySelector("form")!;
const more = find("#task-more");
const names = ["title", "detail", "status", "priority", "labels"] as const;
const input = (name: string) => form.elements.namedItem(name) as HTMLInputElement;
input("status").append(...statuses.map(([value, title]) => option(value, title)));
input("priority").append(...priorities.map((p) => option(p, p === "none" ? "No priority" : p[0].toUpperCase() + p.slice(1))));

function option(value: string, title: string) {
  const o = element("option", title);
  o.value = value;
  return o;
}

/** Opens the task in the editor, or an empty one for a new task. */
export function editTask(p: Project, t: Task | null, actions: Actions) {
  const was: Record<string, string> = {
    title: t?.title ?? "",
    detail: t?.detail ?? "",
    status: t?.status ?? "ready",
    priority: t?.priority ?? "none",
    labels: (t?.labels ?? []).join(", "),
  };
  for (const name of names) input(name).value = was[name];
  find("#task-title").textContent = t ? ref(p, t) : "New task";
  more.replaceChildren(...(t ? details(p, t, actions) : []));

  const save = async () => {
    // Only what was changed here, so that what an agent changed meanwhile stays.
    const fields = Object.fromEntries(names.filter((n) => !t || input(n).value !== was[n]).map((n) => [n, input(n).value]));
    if (!t) return actions.change("add_task", { project: p.id, fields });
    if (Object.keys(fields).length) return actions.change("edit_task", { project: p.id, id: t.id, fields });
    return null;
  };
  const remove = find<HTMLButtonElement>("#task-delete");
  const send = find<HTMLButtonElement>("#task-send");
  remove.hidden = !t;
  send.hidden = !t || !canSend(t);
  remove.onclick = async () => {
    if (!(await confirm(`Delete ${ref(p, t!)}?`, "Its description and history are deleted too. That can't be undone.", "Delete"))) return;
    dialog.close();
    actions.change("delete_task", { project: p.id, id: t!.id });
  };
  send.onclick = async () => {
    if (!form.reportValidity()) return;
    dialog.close();
    if ((await save()) !== undefined) actions.send(p, t!);
  };
  dialog.returnValue = "";
  dialog.onclose = () => {
    if (dialog.returnValue === "ok") save();
  };
  dialog.showModal();
  if (!t) input("title").focus();
}

function details(p: Project, t: Task, actions: Actions): HTMLElement[] {
  const facts: string[] = [];
  const title = (id: string) => {
    const other = p.tasks.find((o) => o.id === id);
    return other ? `${ref(p, other)} ${other.title}` : "a deleted task";
  };
  const cycle = p.cycles?.find((c) => c.id === t.cycle);
  const milestone = p.milestones?.find((m) => m.id === t.milestone);
  if (cycle) facts.push(`Cycle: ${cycle.name}`);
  if (milestone) facts.push(`Milestone: ${milestone.name}`);
  if (t.parent) facts.push(`Sub-task of ${title(t.parent)}`);
  facts.push(...blockers(p, t).map((b) => `Blocked by ${title(b.id)}`));
  facts.push(...(t.relations ?? []).map((r) => `${{ blocks: "Blocks", related: "Related to" }[r.kind] ?? "Duplicate of"} ${title(r.task)}`));

  const out: HTMLElement[] = facts.map((f) => element("p", f, "fact"));
  const session = t.session;
  if (session && actions.hasTerminal(session.id)) {
    out.push(button("Go to its terminal", () => (dialog.close(), actions.showTerminal(session.id))));
  }

  const history = element("details");
  history.open = t.activity?.some((a) => a.comment) ?? false;
  history.append(element("summary", `Activity (${count(t.activity?.length ?? 0, "entry").replace("entrys", "entries")})`));
  for (const a of [...(t.activity ?? [])].reverse()) {
    const line = element("p", `${new Date(a.date).toLocaleString()} · ${a.who} ${a.what}`, "fact");
    history.append(line);
    if (a.comment) history.append(element("p", a.comment, "comment"));
  }
  const comment = element("input");
  comment.placeholder = "Leave a comment and press Enter";
  comment.setAttribute("aria-label", "Comment");
  comment.onkeydown = async (e) => {
    if (e.key !== "Enter" || e.isComposing) return;
    e.preventDefault(); // not the form's Save
    const text = comment.value.trim();
    if (!text) return;
    if ((await actions.change("comment_task", { project: p.id, id: t.id, comment: text })) === undefined) return;
    comment.value = "";
    history.open = true;
    history.querySelector("summary")!.after(element("p", `you: ${text}`, "comment"));
  };
  out.push(history, comment);
  return out;
}
