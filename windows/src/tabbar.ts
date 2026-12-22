import { type Tab, tabNames } from "./app";
import { keysOf, commands, shown } from "./commands";
import { fit, ordered } from "./pure";
import { tabIds } from "./settings-list.ts";
import { setting } from "./settings";
import { button, element } from "./ui";

/** 16×16 line drawings, in the order of tabNames. */
const icons = [
  "M2 2h5v5H2zM9 2h5v5H9zM2 9h5v5H2zM9 9h5v5H9z", "M2 4l1.5 1.5L6 3M8 4h6M2 11l1.5 1.5L6 10M8 11h6", "M2 3h12v10H2zM4.5 6l2 2-2 2M8 10h3",
  "M5 4L1.5 8 5 12M11 4l3.5 4-3.5 4", "M8 2a6 6 0 100 12A6 6 0 008 2zM2 8h12M8 2c-4 4-4 8 0 12M8 2c4 4 4 8 0 12", "M4 3v10M4 8h8M12 8V5M12 8v3",
  "M3 13l7-7M11 2v3M9.5 3.5h3M13 8v2M12 9h2", "M8 2v12M3 3h9l2 2-2 2H3z", "M9 1L3 9h4l-1 6 7-9H9z", "M2 5l6-3 6 3-6 3zM2 8l6 3 6-3M2 11l6 3 6-3",
  "M2 4h12v8H2zM4.5 9.5h.5M7 9.5h.5",
];

function icon(i: number) {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", "0 0 16 16");
  svg.setAttribute("aria-hidden", "true");
  const path = document.createElementNS(ns, "path");
  path.setAttribute("d", icons[i] ?? "M6 2v3M10 2v3M4 5h8v3a4 4 0 01-8 0zM8 12v2"); // a plug: a plugin's
  svg.append(path);
  return svg;
}

/**
 * The project's tabs, in the owner's order and without the hidden ones, named where there is room; the rest in a menu.
 * `host` has to be in the page, so that it has a width.
 */
export function tabBar(host: HTMLElement, current: Tab, plugins: { tab: Tab; title: string }[], badge: (name: Tab) => number, pick: (name: Tab) => void, settings: () => void) {
  const all: Tab[] = [...ordered(tabNames, setting<string[]>("general.tabOrder", [])), ...plugins.map((p) => p.tab)];
  const title = (t: Tab) => plugins.find((p) => p.tab === t)?.title ?? t;
  const at = (t: Tab) => (tabNames as readonly Tab[]).indexOf(t);
  const hidden = setting<string[]>("general.hiddenTabs", []);
  const own = setting<Record<string, string>>("keys", {});
  const make = (name: Tab) => {
    const n = badge(name);
    const b = button("", () => pick(name));
    b.dataset.key = `tab-${name}`;
    const command = commands.find((c) => c.id === `tab.${tabIds[at(name)]}`);
    const keys = command && keysOf(command, own);
    b.title = keys ? `${name} (${shown(keys)})` : title(name);
    b.setAttribute("aria-label", n ? `${name} ${n}` : title(name));
    if (name === current) b.setAttribute("aria-current", "true");
    b.append(icon(at(name)), element("span", title(name)));
    if (n) b.append(element("small", String(n)));
    return b;
  };
  const inBar = all.filter((t) => !hidden.includes(t) || t === current);
  const buttons = new Map(inBar.map((t) => [t as string, make(t)]));
  host.replaceChildren(...buttons.values());
  const widths = new Map([...buttons].map(([t, b]) => {
    const named = b.offsetWidth + 2;
    return [t, { named, icon: named - b.querySelector("span")!.offsetWidth - 4 }];
  }));
  const f = fit([...inBar], current, host.clientWidth, setting("appearance.tabLabels", "always"), 40, (t) => widths.get(t)!);
  for (const [t, b] of buttons) b.querySelector("span")!.hidden = !f.labeled.has(t);
  host.replaceChildren(...f.shown.map((t) => buttons.get(t)!));

  const away = all.filter((t) => hidden.includes(t) && t !== current);
  if (!f.overflow.length && !away.length) return;
  const menu = element("details", "", "menu");
  const items = element("div");
  const summary = element("summary", "⌄");
  summary.setAttribute("aria-label", "More tabs");
  summary.dataset.key = "tab-more";
  const item = (label: string, action: () => unknown) => items.append(button(label, () => ((menu.open = false), action())));
  for (const t of f.overflow as Tab[]) item(title(t), () => pick(t));
  if (away.length) items.append(element("small", "Hidden"));
  for (const t of away) item(title(t), () => pick(t));
  item("Tab settings…", settings);
  menu.append(summary, items);
  host.append(menu);
}
