/**
 * A project's panes as a tree of splits, as the Mac app's PaneLayout.swift, except that a pane holds tabs of
 * terminals. Pure functions: every change gives a new tree. A split has at least two children, none of which splits
 * the same way as it does.
 */
export interface Leaf {
  tabs: string[];
  active: string;
  share: number;
}
export interface Split {
  /** Children side by side; else on top of each other. */
  row: boolean;
  children: Node[];
  share: number;
}
export type Node = Leaf | Split;
export type Edge = "left" | "right" | "top" | "bottom";
export interface Rect {
  x: number;
  y: number;
  w: number;
  h: number;
}
export interface Gap {
  /** The split's place in the tree, and the child the gap comes after. */
  path: number[];
  index: number;
  row: boolean;
  /** Where the child before starts, where the line is and where the child after ends, along the drag. */
  from: number;
  at: number;
  to: number;
  /** The split's whole room. */
  in: Rect;
}

export const isLeaf = (n: Node): n is Leaf => "tabs" in n;
export const leaf = (id: string, share = 1): Leaf => ({ tabs: [id], active: id, share });
export const leaves = (n: Node | null): Leaf[] => (!n ? [] : isLeaf(n) ? [n] : n.children.flatMap(leaves));
export const ids = (n: Node | null) => leaves(n).flatMap((l) => l.tabs);
export const leafOf = (n: Node | null, id: string) => leaves(n).find((l) => l.tabs.includes(id));
const sum = (nodes: Node[]) => nodes.reduce((s, c) => s + c.share, 0);

/** Splits of one child give way to it, and a child that splits the same way as its parent is folded into it. */
function tidy(n: Split): Node | null {
  const flat = n.children.flatMap((c) =>
    !isLeaf(c) && c.row === n.row ? c.children.map((g) => ({ ...g, share: (g.share / sum(c.children)) * c.share })) : [c],
  );
  if (!flat.length) return null;
  return flat.length === 1 ? { ...flat[0], share: n.share } : { ...n, children: flat };
}

/** Every leaf put through `f`; one that becomes null is taken out. */
function map(n: Node, f: (l: Leaf) => Node | null): Node | null {
  if (isLeaf(n)) return f(n);
  return tidy({ ...n, children: n.children.map((c) => map(c, f)).filter((c): c is Node => !!c) });
}

/** Without the terminal; its pane goes with its last one. */
export function without(n: Node | null, id: string): Node | null {
  if (!n) return null;
  return map(n, (l) => {
    const i = l.tabs.indexOf(id);
    if (i < 0) return l;
    const tabs = l.tabs.filter((t) => t !== id);
    if (!tabs.length) return null;
    return { ...l, tabs, active: l.active === id ? tabs[Math.min(i, tabs.length - 1)] : l.active };
  });
}

/** `id` as a tab of the pane that holds `target`, shown there. `id` must not be in the tree. */
export function addTab(n: Node | null, target: string | undefined, id: string): Node {
  if (!n) return leaf(id);
  const to = (target && leafOf(n, target)) || leaves(n)[0];
  return map(n, (l) => (l === to ? { ...l, tabs: [...l.tabs, id], active: id } : l))!;
}

/** `id` in a new pane on `edge` of the one that holds `target`, with half of its room. `id` must not be in the tree. */
export function split(n: Node | null, target: string | undefined, id: string, edge: Edge): Node {
  if (!n) return leaf(id);
  const to = (target && leafOf(n, target)) || leaves(n)[0];
  const row = edge === "left" || edge === "right";
  const after = edge === "right" || edge === "bottom";
  return map(n, (l) => {
    if (l !== to) return l;
    const two = [{ ...l, share: 1 }, leaf(id)];
    return { row, share: l.share, children: after ? two : two.reverse() };
  })!;
}

/** A terminal dragged onto the pane that holds `target`: onto an edge of it, or among its tabs when there is none. */
export function move(n: Node, id: string, target: string, edge?: Edge): Node {
  const from = leafOf(n, id);
  const to = leafOf(n, target);
  if (!from || !to || (from === to && (!edge || from.tabs.length === 1))) return n;
  const anchor = to.tabs.find((t) => t !== id)!;
  const rest = without(n, id);
  return edge ? split(rest, anchor, id, edge) : addTab(rest, anchor, id);
}

/** Without the pane that holds `id`; its terminals keep running, as tabs of the pane before it (or after it). */
export function closePane(n: Node, id: string): Node {
  const all = leaves(n);
  const i = all.findIndex((l) => l.tabs.includes(id));
  if (i < 0 || all.length < 2) return n;
  const gone = all[i];
  const heir = all[i ? i - 1 : 1];
  return map(n, (l) => (l === gone ? null : l === heir ? { ...l, tabs: [...l.tabs, ...gone.tabs] } : l))!;
}

/** `id` shown in its pane. */
export const activate = (n: Node, id: string): Node => map(n, (l) => (l.tabs.includes(id) ? { ...l, active: id } : l))!;

/** Only the terminals that are still there. */
export const prune = (n: Node | null, alive: Set<string>) => ids(n).filter((id) => !alive.has(id)).reduce(without, n);

export const equalize = (n: Node): Node => (isLeaf(n) ? { ...n, share: 1 } : { ...n, share: 1, children: n.children.map(equalize) });

/** The gap after child `index` of the split at `path` moved: `first` is what the child before it gets of the two. */
export function resize(n: Node, path: number[], index: number, first: number): Node {
  if (isLeaf(n)) return n;
  const [head, ...rest] = path;
  if (head !== undefined) return { ...n, children: n.children.map((c, i) => (i === head ? resize(c, rest, index, first) : c)) };
  const total = n.children[index].share + n.children[index + 1].share;
  const share = (i: number) => (i === index ? total * first : total * (1 - first));
  return { ...n, children: n.children.map((c, i) => (i === index || i === index + 1 ? { ...c, share: share(i) } : c)) };
}

/** Each pane's place in a room of 1 by 1, and the gaps between them. */
export function layout(n: Node | null) {
  const panes: { leaf: Leaf; rect: Rect }[] = [];
  const gaps: Gap[] = [];
  const walk = (n: Node, r: Rect, path: number[]) => {
    if (isLeaf(n)) return void panes.push({ leaf: n, rect: r });
    const total = sum(n.children);
    let at = n.row ? r.x : r.y;
    n.children.forEach((c, i) => {
      const size = ((n.row ? r.w : r.h) * c.share) / total;
      if (i) {
        const before = ((n.row ? r.w : r.h) * n.children[i - 1].share) / total;
        gaps.push({ path, index: i - 1, row: n.row, in: r, from: at - before, at, to: at + size });
      }
      walk(c, n.row ? { ...r, x: at, w: size } : { ...r, y: at, h: size }, [...path, i]);
      at += size;
    });
  };
  if (n) walk(n, { x: 0, y: 0, w: 1, h: 1 }, []);
  return { panes, gaps };
}

/** The shown terminal of the pane that touches `id`'s on `edge`; of several, the one along the longest stretch. */
export function neighbour(n: Node | null, id: string, edge: Edge): string | undefined {
  const { panes } = layout(n);
  const me = panes.find((p) => p.leaf.tabs.includes(id))?.rect;
  if (!me) return;
  const row = edge === "left" || edge === "right";
  const overlap = (r: Rect) => {
    const [a, b] = {
      left: [r.x + r.w, me.x],
      right: [r.x, me.x + me.w],
      top: [r.y + r.h, me.y],
      bottom: [r.y, me.y + me.h],
    }[edge];
    if (Math.abs(a - b) > 1e-6) return 0;
    return row ? Math.min(r.y + r.h, me.y + me.h) - Math.max(r.y, me.y) : Math.min(r.x + r.w, me.x + me.w) - Math.max(r.x, me.x);
  };
  return panes.filter((p) => overlap(p.rect) > 1e-6).sort((a, b) => overlap(b.rect) - overlap(a.rect))[0]?.leaf.active;
}

/** The shown terminal of the pane `step` places on in reading order, going round. */
export function next(n: Node | null, id: string, step: number): string | undefined {
  const all = leaves(n);
  const i = all.findIndex((l) => l.tabs.includes(id));
  if (i < 0 || all.length < 2) return;
  return all[(((i + step) % all.length) + all.length) % all.length].active;
}

/** A saved layout, or null when it is not one. */
export function parse(value: unknown): Node | null {
  const n = value as Node;
  const share = typeof n?.share === "number" && n.share > 0;
  if (!share) return null;
  if ("tabs" in n) {
    const ok = Array.isArray(n.tabs) && n.tabs.length && n.tabs.every((t) => typeof t === "string") && n.tabs.includes(n.active);
    return ok ? n : null;
  }
  return Array.isArray(n.children) && n.children.length > 1 && n.children.every((c) => parse(c)) ? n : null;
}
