import { type View, app } from "./app";
import type { Project } from "./model";
import { button, element, emptyState } from "./ui";

export const decisions: View = {
  show: (p, host) => host.replaceChildren(...rows(p)),
  badge: (p) => p.decisions.filter((d) => d.status === "proposed").length,
};

function rows(p: Project): HTMLElement[] {
  if (!p.decisions.length) return [emptyState("signpost", "No decisions yet. Agents propose them here, for you to accept or reject.")];
  return p.decisions.map((d) => {
    const status = d.status ?? "proposed";
    const box = element("article", "", "decision");
    const head = element("div", "", "head");
    head.append(element("h3", d.title), element("span", status[0].toUpperCase() + status.slice(1), status));
    box.append(head);
    if (d.rationale) box.append(element("p", d.rationale));
    box.append(element("small", d.source ?? "Added by you"));
    if (status === "proposed") {
      const decide = (accept: boolean) => app.change("decide", { project: p.id, id: d.id, accept });
      const row = element("div", "", "row");
      row.append(button("Accept", () => decide(true), "primary"), button("Reject", () => decide(false)));
      box.append(row);
    }
    return box;
  });
}
