/** Logic without the page, so scripts/test.mjs can run it. */

export interface Fit {
  shown: string[];
  labeled: Set<string>;
  overflow: string[];
}

/** `ids` in the saved order: the saved ones first, then the rest as they came. */
export const ordered = <T extends string>(ids: readonly T[], order: string[]): T[] =>
  [...(order.filter((id) => ids.includes(id as T)) as T[]), ...ids.filter((id) => !order.includes(id))];

/**
 * Which tabs fit in `width`, and which show their name, as TabBar.fit in the Mac app: "always" names every tab when all
 * fit named, else only the current one; "active" the current one; "never" none. What does not fit goes into the menu;
 * the current tab always stays. A width of 0 (not measured) fits everything.
 */
export function fit(ids: string[], current: string, width: number, mode: string, menuWidth: number, widths: (id: string) => { icon: number; named: number }): Fit {
  const total = (labeled: Set<string>) => ids.reduce((sum, id) => sum + (labeled.has(id) ? widths(id).named : widths(id).icon), 0);
  if (mode === "always" && (!width || total(new Set(ids)) <= width)) return { shown: ids, labeled: new Set(ids), overflow: [] };
  const has = ids.includes(current);
  const labeled = new Set(mode === "never" || !has ? [] : [current]);
  if (!width || total(labeled) <= width) return { shown: ids, labeled, overflow: [] };
  let room = width - menuWidth - (has ? widths(current)[labeled.size ? "named" : "icon"] : 0);
  const fits = new Set(has ? [current] : []);
  for (const id of ids) {
    if (id === current) continue;
    const w = widths(id).icon;
    if (w > room) break;
    room -= w;
    fits.add(id);
  }
  return { shown: ids.filter((id) => fits.has(id)), labeled, overflow: ids.filter((id) => !fits.has(id)) };
}

const numbers = (version: string) => version.split(".").map((n) => parseInt(n, 10) || 0);
/** Whether version `a` is after `b`: "0.10.0" is after "0.9.1". */
export function newer(a: string, b: string): boolean {
  const x = numbers(a), y = numbers(b);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    if ((x[i] ?? 0) !== (y[i] ?? 0)) return (x[i] ?? 0) > (y[i] ?? 0);
  }
  return false;
}

export interface Release {
  tag_name: string;
  html_url: string;
  draft: boolean;
  prerelease: boolean;
}

/** The newest published Windows release (tag `windows-v1.2.3`) after `current`. */
export function update(releases: Release[], current: string): { version: string; url: string } | undefined {
  let found: { version: string; url: string } | undefined;
  for (const r of releases) {
    const version = /^windows-v(\d+(\.\d+)*)$/.exec(r.tag_name)?.[1];
    if (!version || r.draft || r.prerelease || !newer(version, found?.version ?? current)) continue;
    found = { version, url: r.html_url };
  }
  return found;
}

/** How well `query`'s letters are found in `text`, in order; null when they are not. Higher is better: runs and word starts count. */
export function fuzzy(query: string, text: string): number | null {
  const q = query.toLowerCase().replace(/\s+/g, ""), t = text.toLowerCase();
  if (!q) return 0;
  const whole = t.indexOf(q);
  if (whole >= 0) return 1000 - whole - t.length / 100 + (whole === 0 || /\W/.test(t[whole - 1]) ? 100 : 0);
  let score = 0, at = -1;
  for (const c of q) {
    const i = t.indexOf(c, at + 1);
    if (i < 0) return null;
    score += i === at + 1 ? 8 : i === 0 || /\W/.test(t[i - 1]) ? 6 : 1;
    at = i;
  }
  return score - t.length / 100;
}
