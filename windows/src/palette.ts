import { type Command, commands, keysOf, shown } from "./commands";
import { fuzzy } from "./pure";
import { setting } from "./settings";
import { element } from "./ui";
import "./palette.css";

/** What else it finds besides the commands: projects, tasks, themes. `hidden` ones only show when searched for. */
export interface Entry {
  title: string;
  group: string;
  hidden?: boolean;
  run(): unknown;
}

/** Ids of the commands used, newest first. */
const recent: string[] = [];
export function runCommand(c: Command) {
  const i = recent.indexOf(c.id);
  if (i >= 0) recent.splice(i, 1);
  recent.unshift(c.id);
  return c.run();
}

const dialog = element("dialog", "", "palette");
const input = element("input");
const list = element("ul");
input.placeholder = "Run a command…";
input.setAttribute("aria-label", "Run a command");
input.setAttribute("role", "combobox");
input.setAttribute("aria-expanded", "true");
input.setAttribute("aria-controls", "palette-list");
list.id = "palette-list";
list.setAttribute("role", "listbox");
dialog.setAttribute("aria-label", "Command palette");
dialog.append(input, list);
document.body.append(dialog);

let entries: (Entry & { keys?: string | null })[] = [];
let found: typeof entries = [];
let picked = 0;

function filter() {
  const query = input.value.trim();
  found = query
    ? entries
        .map((e) => ({ e, score: fuzzy(query, `${e.title}`) }))
        .filter((x) => x.score !== null)
        .sort((a, b) => b.score! - a.score!)
        .slice(0, 100)
        .map((x) => x.e)
    : entries.filter((e) => !e.hidden);
  picked = 0;
  list.replaceChildren(
    ...found.map((e, i) => {
      const row = element("li");
      row.id = `palette-${i}`;
      row.setAttribute("role", "option");
      row.append(element("span", e.title), element("small", e.group), element("span", "", "space"));
      if (e.keys) row.append(element("kbd", shown(e.keys)));
      row.onclick = () => choose(i);
      return row;
    }),
  );
  if (!found.length) list.append(element("li", "Nothing matches.", "none"));
  mark();
}

function mark() {
  [...list.children].forEach((row, i) => row.setAttribute("aria-selected", String(i === picked)));
  list.children[picked]?.scrollIntoView({ block: "nearest" });
  input.setAttribute("aria-activedescendant", found.length ? `palette-${picked}` : "");
}

function choose(i: number) {
  const e = found[i];
  if (!e) return;
  dialog.close();
  e.run();
}

input.oninput = filter;
input.onkeydown = (e) => {
  if (e.key === "ArrowDown") picked = Math.min(picked + 1, found.length - 1);
  else if (e.key === "ArrowUp") picked = Math.max(picked - 1, 0);
  else if (e.key === "Enter") choose(picked);
  else return;
  e.preventDefault();
  mark();
};
dialog.onclick = (e) => {
  if (e.target === dialog) dialog.close(); // the backdrop
};

export function openPalette(extra: Entry[]) {
  if (document.querySelector("dialog[open]")) return;
  const own = setting<Record<string, string>>("keys", {});
  const rank = (id: string) => (recent.includes(id) ? recent.indexOf(id) : recent.length);
  const usable = commands.filter((c) => c.id !== "palette.open" && (c.when?.() ?? true)).sort((a, b) => rank(a.id) - rank(b.id));
  entries = [...usable.map((c) => ({ title: c.title, group: "", keys: keysOf(c, own), run: () => runCommand(c) })), ...extra];
  input.value = "";
  dialog.showModal();
  filter();
}
