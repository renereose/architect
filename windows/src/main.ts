import { invoke } from "@tauri-apps/api/core";
import { ask, message, open } from "@tauri-apps/plugin-dialog";

/** The parts of a project shown here; see Sources/Architect/Core/Models.swift for all of it. */
interface Project {
  id: string;
  name: string;
  path: string;
  worktree?: string;
  tasks: { status?: string }[];
  decisions: unknown[];
}

const list = document.querySelector<HTMLUListElement>("#projects")!;
const page = document.querySelector<HTMLElement>("#project")!;
const add = document.querySelector<HTMLButtonElement>("#add")!;
const rename = document.querySelector<HTMLDialogElement>("#rename")!;

let projects: Project[] = [];
let selected = localStorage.getItem("selected");

function element<K extends keyof HTMLElementTagNameMap>(tag: K, text = "", className = ""): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag);
  e.textContent = text;
  e.className = className;
  return e;
}

function button(label: string, action: () => unknown, disabled = false) {
  const b = element("button", label);
  b.disabled = disabled;
  b.onclick = action;
  return b;
}

const count = (n: number, word: string) => `${n} ${word}${n === 1 ? "" : "s"}`;
const openTasks = (p: Project) => p.tasks.filter((t) => t.status !== "done" && t.status !== "canceled").length;

function select(id: string) {
  selected = id;
  localStorage.setItem("selected", id);
  render();
}

function render() {
  const current = projects.find((p) => p.id === selected) ?? projects[0];
  selected = current?.id ?? null; // so moving the first project does not select another one
  list.replaceChildren(
    ...projects.map((p) => {
      const row = button(p.name, () => select(p.id));
      row.title = p.path;
      if (p === current) row.setAttribute("aria-current", "page");
      const n = openTasks(p);
      if (n) row.append(element("small", String(n)));
      const item = element("li");
      item.append(row);
      return item;
    }),
  );
  if (!current) {
    page.replaceChildren(element("h2", "No projects yet"), element("p", "Add a folder to start."));
    return;
  }
  const i = projects.indexOf(current);
  const actions = element("div", "", "actions");
  actions.append(
    button("Rename…", () => askName(current)),
    button("Move up", () => change("move_project", { id: current.id, step: -1 }), i === 0),
    button("Move down", () => change("move_project", { id: current.id, step: 1 }), i === projects.length - 1),
    button("Remove…", () => remove(current)),
  );
  page.replaceChildren(
    element("h2", current.name),
    element("p", current.worktree ?? current.path, "path"),
    element("p", `${count(openTasks(current), "open task")}, ${count(current.decisions.length, "decision")}`),
    actions,
  );
}

/** Runs a command that changes the projects, and shows what they are now. */
async function change(command: string, args: Record<string, unknown>) {
  try {
    const result = await invoke(command, args);
    projects = await invoke<Project[]>("projects");
    render();
    return result;
  } catch (error) {
    await message(String(error), { title: "Architect", kind: "error" });
  }
}

function askName(p: Project) {
  const input = rename.querySelector("input")!;
  input.value = p.name;
  rename.returnValue = "";
  rename.onclose = () => {
    if (rename.returnValue === "ok") change("rename_project", { id: p.id, name: input.value });
  };
  rename.showModal();
  input.select();
}

async function remove(p: Project) {
  const lost = [
    p.tasks.length && count(p.tasks.length, "task"),
    p.decisions.length && count(p.decisions.length, "decision"),
  ].filter(Boolean);
  const warning = lost.length ? `This deletes its ${lost.join(" and ")}. That can't be undone. ` : "";
  const yes = await ask(`${warning}The folder itself is not touched.`, {
    title: `Remove ${p.name}?`,
    kind: "warning",
    okLabel: "Remove",
    cancelLabel: "Cancel",
  });
  if (yes) await change("remove_project", { id: p.id });
}

rename.querySelector<HTMLButtonElement>("[value=cancel]")!.onclick = () => rename.close();
add.onclick = async () => {
  const path = await open({ directory: true, title: "Add a project folder" });
  if (!path) return;
  const id = await change("add_project", { path });
  if (typeof id === "string") select(id);
};

try {
  projects = await invoke<Project[]>("projects");
  render();
  const aside = await invoke<string | null>("set_aside");
  if (aside) {
    await message(`projects.json could not be read. It was kept as ${aside}, and Architect started empty.`, {
      title: "Architect",
      kind: "warning",
    });
  }
} catch (error) {
  add.disabled = true;
  page.replaceChildren(element("h2", "Architect can't start"), element("p", String(error)));
}
