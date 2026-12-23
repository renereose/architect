/** What a paired Mac may use on this PC: everything, or the projects in some folders. src-tauri/src/access.rs keeps to it. */
import { invoke } from "@tauri-apps/api/core";
import { open } from "@tauri-apps/plugin-dialog";
import { button, count, element, fail } from "./ui";

/** The folders it may use, or null for everything. */
export type Access = string[] | null;

const last = (path: string) => path.split(/[\\/]/).filter(Boolean).pop() ?? path;
export const accessText = (a: Access) => (!a ? "Everything" : a.length === 1 ? `Only ${last(a[0])}` : `Only ${count(a.length, "folder")}`);

/** Asks what `who` may use, and gives it to `save`. A refusal of the PC's shows in the dialog, which then stays. */
export async function chooseAccess(who: string, now: Access, action: string, save: (access: Access) => Promise<unknown>) {
  const projects = await invoke<{ name: string; path: string }[]>("projects").catch((e) => (fail(e), []));
  const dialog = element("dialog", "", "remote-access"), form = element("form"), title = element("h2", `What ${who} may use`);
  title.id = "remote-access-title";
  dialog.setAttribute("aria-labelledby", title.id);
  const picked = new Set(now ?? []);
  const rows = new Map(projects.map((p) => [p.path, p.name]));
  const list = element("div", "", "remote-access-folders"), problem = element("p", "", "problem");
  problem.setAttribute("role", "alert");

  const choice = (name: string, help: string, on: boolean) => {
    const label = element("label", "", "remote-access-choice"), radio = element("input"), text = element("div");
    radio.type = "radio";
    radio.name = "access";
    radio.checked = on;
    text.append(element("strong", name), element("small", help));
    label.append(radio, text);
    form.append(label);
    radio.onchange = () => draw();
    return radio;
  };
  const all = choice("Everything", "All projects, terminals and Claude, web servers, and every file your Windows account can open. For your own Mac.", !now);
  const some = choice("Only some folders", "The projects in them: tasks, decisions, files, and changes to commit. No terminals, Claude or web servers, because those reach the whole PC.", !!now);

  const add = button("Add another folder…", async () => {
    const path = await open({ directory: true, title: "Share a folder" });
    if (path) picked.add(path), draw();
  });
  const note = element("small", "New projects in a shared folder are shared too. Changed files are real changes: what is in them runs as you when you start or build the project.");
  form.append(list, add, note, problem);
  function draw() {
    [list.hidden, add.hidden, note.hidden] = [all.checked, all.checked, all.checked];
    for (const path of picked) if (!rows.has(path)) rows.set(path, last(path));
    list.replaceChildren(...[...rows].map(([path, name]) => {
      const label = element("label"), box = element("input"), text = element("div");
      box.type = "checkbox";
      box.checked = picked.has(path);
      box.onchange = () => void (box.checked ? picked.add(path) : picked.delete(path));
      text.append(element("span", name), element("small", path));
      label.append(box, text);
      return label;
    }));
  }
  draw();

  const foot = element("menu"), ok = element("button", action, "primary");
  ok.type = "submit";
  foot.append(button("Cancel", () => dialog.close()), ok);
  form.append(foot);
  form.onsubmit = async (e) => {
    e.preventDefault();
    ok.disabled = true;
    try {
      await save(some.checked ? [...picked] : null);
      dialog.close();
    } catch (error) {
      problem.textContent = String(error);
    }
    ok.disabled = false;
  };
  dialog.append(title, form);
  dialog.onclose = () => dialog.remove();
  document.body.append(dialog);
  dialog.showModal();
}
