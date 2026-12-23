import { app } from "./app";
import { graph, paint, place, scanned, svg } from "./graph";
import { button, element, emptyState, run } from "./ui";

interface Item {
  id: string;
  kind: "command" | "agent" | "skill";
  scope: "project" | "user";
  name: string;
  description: string;
  model: string;
  file: string;
  path: string | null;
  uses: string[];
  usedBy: string[];
}

const kinds = ["command", "agent", "skill"] as const;
const W = 168;
const H = 56;
const DOWN = 16;
const ACROSS = 80;
const PAD = 20;
const HEAD = 24;

/** What is searched for, per project. */
const searches = new Map<string, string>();

export const skills = scanned<Item[]>(
  "claude_items",
  5000,
  (p) => ({ id: p.id }),
  (p, host) => {
    let selected: string | null = null;
    let items: Item[] = [];

    const root = element("div", "", "g-skills");
    const search = element("input");
    search.type = "search";
    search.placeholder = "Search";
    search.setAttribute("aria-label", "Search commands, agents and skills");
    search.value = searches.get(p.id) ?? "";
    search.oninput = () => (searches.set(p.id, search.value), draw(items));
    const empty = emptyState("wand", "");
    const drawing = element("div");
    const cards = element("div", "", "g-cards");
    root.append(element("p", "Read from this project's .claude folder and your own: commands, agents and skills, and who calls whom.", "g-quiet"), search, empty, drawing, cards);
    host.append(root);

    const map = (found: Item[]) => {
      const at = new Map<string, [number, number]>();
      const nodes: HTMLElement[] = [];
      let height = 0;
      kinds.forEach((kind, column) => {
        const x = PAD + column * (W + ACROSS);
        const heading = element("small", `${kind[0].toUpperCase()}${kind.slice(1)}s`, "g-label");
        nodes.push(place(heading, x, PAD, W, HEAD));
        found.filter((i) => i.kind === kind).forEach((i, row) => {
          at.set(i.id, [x, PAD + HEAD + row * (H + DOWN)]);
          height = Math.max(height, PAD + HEAD + row * (H + DOWN) + H);
        });
      });
      const chosen = found.find((i) => i.id === selected);
      const wires: Node[] = [];
      for (const item of found) {
        const [x, y] = at.get(item.id)!;
        const b = button("", () => ((selected = selected === item.id ? null : item.id), draw(items)), `g-node g-${item.kind}`);
        b.dataset.key = `node-${item.id}`;
        b.setAttribute("aria-pressed", String(item === chosen));
        b.title = item.name;
        b.classList.toggle("faded", !!chosen && item !== chosen && !chosen.uses.includes(item.id) && !chosen.usedBy.includes(item.id));
        b.append(element("strong", item.name, "g-mono"), element("small", [item.kind, item.model, item.scope === "user" ? "yours" : ""].filter(Boolean).join(" · ")));
        nodes.push(place(b, x, y, W, H));

        for (const used of item.uses) {
          const to = at.get(used);
          if (!to) continue;
          const from = [x + W, y + H / 2];
          const same = to[0] === x; // in the same column: bulge out to the right
          const end = [same ? to[0] + W : to[0], to[1] + H / 2];
          const bend = same ? 60 + Math.abs(y - to[1]) / 4 : (end[0] - from[0]) / 2;
          const d = `M${from} C${from[0] + bend},${from[1]} ${same ? end[0] + bend : end[0] - bend},${end[1]} ${end}`;
          wires.push(svg("path", { d, class: selected === item.id || selected === used ? "g-wire hot" : "g-wire" }));
        }
      }
      return graph("skills", PAD * 2 + 3 * W + 2 * ACROSS + 40, Math.max(300, height + PAD), wires, nodes);
    };

    const card = (i: Item, names: Map<string, string>) => {
      const box = element("article", "", "g-card");
      const top = element("div", "", "g-top");
      top.append(element("strong", i.name, "g-mono"), element("span", i.scope === "user" ? `Your ${i.kind}` : i.kind[0].toUpperCase() + i.kind.slice(1), `g-kind g-${i.kind}`));
      box.append(top);
      const usedBy = i.usedBy.map((id) => names.get(id)).join(", ");
      const uses = i.uses.map((id) => names.get(id)).join(", ");
      if (i.kind === "skill" && usedBy) box.append(element("span", `Used by ${usedBy}`, "g-blue"));
      else if (i.kind !== "skill" && i.model) box.append(element("span", i.model, "g-blue"));
      if (i.description) box.append(element("p", i.description));
      if (uses) box.append(element("small", `Uses: ${uses}`));
      // The whole card opens the file, or shows one that lies outside the project.
      const open = () => (i.path ? app.openFile(p, i.path) : run("reveal", { path: i.file }));
      box.dataset.key = `open-${i.id}`;
      box.tabIndex = 0;
      box.role = "button";
      box.title = i.path ? "Open" : "Show in folder";
      box.onclick = open;
      box.onkeydown = (e) => {
        if (e.key === "Enter" || e.key === " ") (e.preventDefault(), open());
      };
      return box;
    };

    function draw(next: Item[]) {
      items = next;
      const q = search.value.trim().toLowerCase();
      const found = items.filter((i) => `${i.name} ${i.description} ${i.kind}`.toLowerCase().includes(q));
      search.hidden = !items.length;
      empty.querySelector("p")!.textContent = items.length ? "Nothing matches the search." : "No commands, agents or skills in this project's .claude folder or yours yet.";
      empty.hidden = !!found.length;
      drawing.hidden = !found.length;
      paint(drawing, [found, selected], () => (found.length ? [map(found)] : []));
      const names = new Map(items.map((i) => [i.id, i.name]));
      paint(cards, found, () => found.map((i) => card(i, names)));
    }
    return draw;
  },
);
