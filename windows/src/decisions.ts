import { type View, app } from "./app";
import type { Project } from "./model";
import { button, element } from "./ui";

export const decisions: View = {
  show: (p, host) => host.replaceChildren(...rows(p)),
  badge: (p) => p.decisions.filter((d) => d.status === "proposed").length,
};

function rows(p: Project): HTMLElement[] {
  if (!p.decisions.length) return [element("p", "No decisions yet. Agents propose them here, for you to accept or reject.")];
  const proposedFirst = [...p.decisions].sort((a, b) => Number(b.status === "proposed") - Number(a.status === "proposed"));
  return proposedFirst.map((d) => {
    const box = element("article", "", "decision");
    box.append(element("h3", d.title), element("small", `${d.status ?? "proposed"} · ${d.source ?? "Added by you"}`));
    if (d.rationale) box.append(element("p", d.rationale));
    if (d.status === "proposed") {
      const decide = (accept: boolean) => app.change("decide", { project: p.id, id: d.id, accept });
      const row = element("div", "", "row");
      row.append(button("Accept", () => decide(true), "primary"), button("Reject", () => decide(false)));
      box.append(row);
    }
    return box;
  });
}
