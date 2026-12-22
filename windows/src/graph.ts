import { invoke } from "@tauri-apps/api/core";
import type { View } from "./app";
import type { Project } from "./model";
import { element } from "./ui";
import "./graphs.css";

export function svg(tag: string, attributes: Record<string, string | number>, ...children: Node[]) {
  const e = document.createElementNS("http://www.w3.org/2000/svg", tag);
  for (const [name, value] of Object.entries(attributes)) e.setAttribute(name, String(value));
  e.append(...children);
  return e;
}

export function place<T extends HTMLElement>(e: T, x: number, y: number, width: number, height: number) {
  Object.assign(e.style, { left: `${x}px`, top: `${y}px`, width: `${width}px`, height: `${height}px` });
  return e;
}

/** A scrolling drawing: wires in SVG behind, nodes as HTML in front so that they are real buttons. */
export function graph(label: string, width: number, height: number, wires: Node[], nodes: HTMLElement[]) {
  const box = element("div", "", "g-graph");
  box.dataset.scroll = label;
  const canvas = element("div", "", "g-canvas");
  canvas.style.width = `${width}px`;
  canvas.style.height = `${height}px`;
  const drawing = svg("svg", { width, height, "aria-hidden": "true" }, ...wires);
  canvas.append(drawing, ...nodes);
  box.append(canvas);
  return box;
}

/** Fills `box` again only when what it shows changed, and keeps scrolling and focus. */
export function paint(box: HTMLElement, shows: unknown, build: () => Node[]) {
  const signature = JSON.stringify(shows);
  if (box.dataset.shows === signature) return;
  box.dataset.shows = signature;
  const focused = box.contains(document.activeElement) ? (document.activeElement as HTMLElement).dataset.key : undefined;
  const areas = () => [box, ...box.querySelectorAll<HTMLElement>("[data-scroll]")];
  const scrolled = new Map(areas().map((a) => [a.dataset.scroll, [a.scrollLeft, a.scrollTop]]));
  box.replaceChildren(...build());
  for (const a of areas()) {
    const at = scrolled.get(a.dataset.scroll);
    if (at) [a.scrollLeft, a.scrollTop] = at;
  }
  if (focused) box.querySelector<HTMLElement>(`[data-key="${CSS.escape(focused)}"]`)?.focus({ preventScroll: true });
}

/**
 * A tab that reads from disk every few seconds while it is shown. `make` builds its parts once per project and gives
 * what draws them.
 */
export function scanned<T>(
  command: string,
  every: number,
  args: (p: Project) => Record<string, unknown>,
  make: (p: Project, host: HTMLElement, again: () => void) => (data: T) => void,
): View {
  let key = "";
  let timer: number | undefined;
  let data: { value: T } | undefined;
  let draw: ((data: T) => void) | undefined;
  let load = () => {};

  return {
    show(p, host) {
      const now = `${p.id} ${p.worktree ?? p.path}`;
      if (now !== key) {
        key = now;
        data = draw = undefined;
        clearInterval(timer);
        timer = undefined;
        host.replaceChildren(element("p", "Loading…", "g-quiet"));
        let busy = false;
        let stale = false;
        load = async () => {
          if (busy) return void (stale = true);
          busy = true;
          try {
            const value = await invoke<T>(command, args(p));
            if (key !== now) return; // the owner has left this project
            data = { value };
            if (!draw) {
              host.replaceChildren();
              draw = make(p, host, () => load());
            }
            draw(value);
          } catch (error) {
            if (key !== now) return;
            data = draw = undefined;
            host.replaceChildren(element("p", String(error), "g-error"));
          } finally {
            busy = false;
            if (stale && key === now) {
              stale = false;
              load();
            }
          }
        };
      } else if (data) draw?.(data.value);
      if (timer === undefined) {
        load();
        timer = setInterval(() => load(), every);
      }
    },
    hide() {
      clearInterval(timer);
      timer = undefined;
    },
  };
}
