import { invoke } from "@tauri-apps/api/core";
import "./changes.css";
import { app } from "./app";
import { icon } from "./icons";
import type { Project } from "./model";
import { button, confirm, element } from "./ui";

interface Worktree { path: string; branch: string; current: boolean; main: boolean; own: boolean }
interface State { branch: string; branches: string[]; worktrees: Worktree[]; moved?: boolean }

/** One per project, so it stays open while the header is drawn again. */
const menus = new Map<string, { menu: HTMLDetailsElement; drawn: string; reading: boolean }>();

/** The current branch in the header, with its menu. Hidden for a folder that is not a git repository. */
export function branchMenu(p: Project): HTMLElement {
  let m = menus.get(p.id);
  if (!m) {
    const menu = element("details", "", "menu branch");
    menu.hidden = true;
    const summary = element("summary");
    summary.title = "Switch branch or worktree";
    summary.dataset.key = "branch";
    menu.append(summary, element("div"));
    menu.ontoggle = () => menu.open && read(p.id);
    menus.set(p.id, (m = { menu, drawn: "", reading: false }));
  }
  read(p.id);
  return m.menu;
}

/** Branches also change from the terminals: read again on every redraw, on focus and when the menu opens. */
async function read(id: string) {
  const m = menus.get(id)!;
  if (m.reading) return;
  m.reading = true;
  const state = await invoke<State | null>("git_state", { id }).catch(() => null);
  m.reading = false;
  if (state?.moved) return void app.change("git_state", { id }); // loads the projects again
  const drawn = JSON.stringify(state);
  if (drawn === m.drawn) return;
  m.drawn = drawn;
  m.menu.hidden = !state;
  if (state) draw(id, m.menu, state);
}

addEventListener("focus", () => {
  const p = app.current?.();
  if (p && menus.has(p.id)) read(p.id);
});

function draw(id: string, menu: HTMLDetailsElement, git: State) {
  const summary = menu.querySelector("summary")!;
  summary.replaceChildren(icon("branch"), element("span", git.branch), icon("down"));
  summary.setAttribute("aria-label", `Branch ${git.branch}. Switch branch or worktree`);
  const items = menu.querySelector("div")!;
  const focused = (document.activeElement as HTMLElement | null)?.dataset.key;
  const item = (label: string, action: () => unknown, checked = false) => {
    const b = button(checked ? `✓ ${label}` : label, () => ((menu.open = false), action()));
    b.dataset.key = `branch-${label}`;
    if (checked) b.setAttribute("aria-current", "true");
    items.append(b);
    return b;
  };
  items.replaceChildren(element("small", "Switch branch"));
  for (const branch of git.branches) {
    const here = branch === git.branch;
    // git refuses a branch that another worktree has checked out
    const b = item(branch, () => here || app.change("git_switch", { id, branch, create: false }), here);
    b.disabled = !here && git.worktrees.some((w) => w.branch === branch);
  }
  item("New branch…", async () => {
    const branch = await askName("New branch", "Starts at the current commit and switches to it.");
    if (branch) await app.change("git_switch", { id, branch, create: true });
  });
  items.append(element("small", "Worktrees"));
  for (const w of git.worktrees) {
    const name = w.path.split(/[\\/]/).filter(Boolean).pop() ?? w.path;
    const b = item(`${name} · ${w.branch}`, () => w.current || app.change("git_use_worktree", { id, path: w.path }), w.current);
    b.title = w.path;
    if (w.main || w.own) continue;
    b.classList.add("removable");
    const remove = item("✕", async () => {
      const text = `The folder ${w.path} and the files in it are deleted, also ignored ones such as .env or node_modules. They don't go to the Recycle Bin. The branch ${w.branch} stays. Git refuses while there are changes or untracked files.`;
      if (await confirm(`Remove the worktree ${name}?`, text, "Remove")) await app.change("git_remove_worktree", { id, path: w.path });
    });
    remove.setAttribute("aria-label", `Remove the worktree ${name}`);
    remove.title = "Remove worktree…";
    remove.dataset.key = `branch-remove-${w.path}`;
  }
  item("New worktree…", async () => {
    const branch = await askName("New worktree", "Checks the branch out (creating it if needed) in a folder next to the repository and makes that folder this project's active one.");
    if (branch) await app.change("git_add_worktree", { id, branch });
  });
  if (focused) items.querySelector<HTMLElement>(`[data-key="${CSS.escape(focused)}"]`)?.focus();
}

/** Asks for a branch name; empty when cancelled. */
function askName(title: string, text: string): Promise<string> {
  const dialog = element("dialog", "", "branch-name");
  const form = element("form");
  form.method = "dialog";
  const input = element("input");
  input.required = true;
  input.spellcheck = false;
  const label = element("label", "Branch name");
  label.append(input);
  const row = element("menu");
  const ok = element("button", "Create", "primary");
  ok.value = "ok";
  row.append(button("Cancel", () => dialog.close()), ok);
  form.append(element("h3", title), element("p", text, "fact"), label, row);
  dialog.append(form);
  document.body.append(dialog);
  return new Promise((done) => {
    dialog.onclose = () => {
      done(dialog.returnValue === "ok" ? input.value.trim() : "");
      dialog.remove();
    };
    dialog.showModal();
  });
}
