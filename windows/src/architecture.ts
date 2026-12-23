import { app } from "./app";
import { graph, paint, place, scanned, svg } from "./graph";
import { button, element, emptyState } from "./ui";

interface Box {
  id: string;
  name: string;
  x: number;
  y: number;
  kind: "docker" | "local" | "stopped" | "";
  status: string;
  file: string | null;
}
interface Line {
  from: string;
  to: string;
  curve: [number, number][];
  label: string;
  x: number;
  y: number;
  width: number;
}
type Data = null | { error: string } | { nodes: Box[]; edges: Line[]; width: number; height: number };

/**
 * What the button asks Claude. It is typed into a terminal, so it is fixed text without quotes, $, % or backticks,
 * which PowerShell and cmd would read. Keep its meaning as in ArchScan.prompt of the Mac app.
 */
const prompt =
  "Map this project's architecture and write it to .architect/architecture.json (create the folder). Read the compose files, the package scripts (package.json, Makefile, Procfile and similar) and the main imports and clients to find the services, datastores, queues, workers and frontends, and how they talk to each other. Use this JSON shape, with every key and every text value in double quotes: {nodes:[{id:api, name:API, detail:what it is in one short phrase, match:compose service name or the process name that runs it, port:8080}], edges:[{from:web, to:api, label:HTTPS}]}. Edges go from the caller to what it calls, with a one-word label (HTTPS, SQL, enqueue, jobs, reads, writes). At most 12 nodes. Leave out match or port when unknown. Write only that file and then stop.";

export const architecture = scanned<Data>(
  "architecture",
  3000,
  (p) => ({ id: p.id }),
  (p, host) => {
    const root = element("div", "", "g-arch");
    host.append(root);
    const generate = (label: string) => {
      const b = button(label, () => app.runInTerminal(p, "Architecture map", `claude "${prompt}"`));
      b.dataset.key = "generate";
      return b;
    };

    const map = (data: Extract<Data, { nodes: Box[] }>) => {
      const wires: Node[] = data.edges.flatMap((e) => {
        const [s, c1, c2, t] = e.curve;
        const angle = Math.atan2(t[1] - c2[1], t[0] - c2[0]);
        const tip = (turn: number) => `${t[0] - 9 * Math.cos(angle + turn)},${t[1] - 9 * Math.sin(angle + turn)}`;
        const out = [
          svg("path", { d: `M${s} C${c1} ${c2} ${t}`, class: "g-wire" }),
          svg("path", { d: `M${t} L${tip(-0.45)} L${tip(0.45)} Z`, class: "g-arrow" }),
        ];
        if (e.label) {
          const text = svg("text", { x: e.x, y: e.y });
          text.textContent = e.label;
          out.push(svg("rect", { x: e.x - e.width / 2, y: e.y - 9, width: e.width, height: 18, rx: 6, class: "g-behind" }), text);
        }
        return out;
      });
      const nodes = data.nodes.map((n) => {
        // A node that names a file of the project opens it.
        const box = n.file ? button("", () => app.openFile(p, n.file!), `g-node g-${n.kind || "off"}`) : element("div", "", `g-node g-${n.kind || "off"}`);
        box.dataset.key = `arch-${n.id}`;
        box.title = [n.name, n.status, n.file && `Open ${n.file}`].filter(Boolean).join("\n");
        box.append(element("strong", n.name), element("small", n.status));
        return place(box, n.x, n.y, 168, 72);
      });
      // The labels are drawn after all wires, so that no later wire crosses them.
      wires.sort((a, b) => +((a as Element).tagName !== "path") - +((b as Element).tagName !== "path"));
      return graph("arch", data.width, data.height, wires, nodes);
    };

    return (data) =>
      paint(root, data, () => {
        if (!data) {
          const none = emptyState("stack", "No architecture map yet. An agent can draw one from the compose file, package scripts and imports.", ["Generate with Claude", () => app.runInTerminal(p, "Architecture map", `claude "${prompt}"`)]);
          return [none];
        }
        const head = element("div", "", "g-head");
        head.append(
          element("p", "Drawn from .architect/architecture.json, which an agent writes from the compose file, package scripts and imports, then overlaid with what is running now. Blue border is Docker, orange is a local process, grey is not running.", "g-quiet"),
          generate("Regenerate with Claude"),
        );
        return [head, "error" in data ? element("p", data.error, "g-error") : map(data)];
      });
  },
);
