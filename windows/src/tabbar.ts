import { type Tab, tabNames } from "./app";
import { keysOf, commands, shown } from "./commands";
import { fit, ordered } from "./pure";
import { tabIds } from "./settings-list.ts";
import { setting } from "./settings";
import { type IconName, icon } from "./icons";
import { button, element } from "./ui";

/** In the order of tabNames. */
const icons: IconName[] = ["overview", "tasks", "terminal", "code", "globe", "runs", "wand", "signpost", "bolt", "stack", "drive"];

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
    b.append(icon(icons[at(name)] ?? "plug"), element("span", title(name)));
    return b;
  };
  const inBar = all.filter((t) => !hidden.includes(t) || t === current);
  const buttons = new Map(inBar.map((t) => [t as string, make(t)]));
  host.replaceChildren(...buttons.values());
  const widths = new Map([...buttons].map(([t, b]) => {
    const named = b.offsetWidth + 2;
    return [t, { named, icon: named - b.querySelector("span")!.offsetWidth - 4 }];
  }));
  const f = fit([...inBar], current, host.clientWidth, setting("appearance.tabLabels", "always"), 25, (t) => widths.get(t)!);
  for (const [t, b] of buttons) b.querySelector("span")!.hidden = !f.labeled.has(t);
  host.replaceChildren(...f.shown.map((t) => buttons.get(t)!));

  const away = all.filter((t) => hidden.includes(t) && t !== current);
  if (!f.overflow.length && !away.length) return;
  const menu = element("details", "", "menu");
  const items = element("div");
  const summary = element("summary");
  summary.append(icon("down"));
  summary.title = "More tabs";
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
