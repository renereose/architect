/** Small line drawings on a 16×16 grid, named for what they show. Drawn for this app, not copied from a symbol font. */
const paths = {
  sidebar: "M2 3h12v10H2zM6 3v10", plus: "M8 3v10M3 8h10", minus: "M3 8h10", close: "M4 4l8 8M12 4l-8 8", check: "M3 8.5l3 3 7-7",
  down: "M4 6l4 4 4-4", right: "M6 4l4 4-4 4", left: "M10 4L6 8l4 4", up: "M4 10l4-4 4 4",
  gear: "M8 5.5a2.5 2.5 0 100 5 2.5 2.5 0 000-5zM8 1.5v2M8 12.5v2M1.5 8h2M12.5 8h2M3.4 3.4l1.4 1.4M11.2 11.2l1.4 1.4M12.6 3.4l-1.4 1.4M4.8 11.2l-1.4 1.4",
  overview: "M2.5 2.5h4.5v4.5H2.5zM9 2.5h4.5v4.5H9zM2.5 9h4.5v4.5H2.5zM9 9h4.5v4.5H9z",
  tasks: "M2 4l1.5 1.5L6 3M8 4.5h6M2 11l1.5 1.5L6 10M8 11.5h6",
  terminal: "M2 3h12v10H2zM4.5 6l2 2-2 2M8 10.5h3.5", code: "M5 4.5L1.5 8 5 11.5M11 4.5L14.5 8 11 11.5M9.5 3l-3 10",
  globe: "M8 2a6 6 0 100 12A6 6 0 008 2zM2 8h12M8 2c-4 4-4 8 0 12M8 2c4 4 4 8 0 12",
  runs: "M3.5 3a1.5 1.5 0 100 3 1.5 1.5 0 000-3zM12.5 3a1.5 1.5 0 100 3 1.5 1.5 0 000-3zM8 10a1.5 1.5 0 100 3 1.5 1.5 0 000-3zM6 4.5h4M4.5 6.2l2.6 4M11.5 6.2l-2.6 4",
  wand: "M2.5 13.5l8-8M12 1.5v3M10.5 3h3M13.5 8v2M12.5 9h2M5 2.5v2M4 3.5h2",
  signpost: "M8 2v12M5.5 14h5M3 3.5h8.5L13.5 5.5 11.5 7.5H3z", bolt: "M1.5 10l4-4 4 3 5-5M1.5 13l4-3 4 2 5-4",
  stack: "M2 5l6-3 6 3-6 3zM2 8l6 3 6-3M2 11l6 3 6-3", drive: "M2.5 9l1.5-5h8l1.5 5M2 9h12v3.5H2zM11 10.8h.5M8.5 10.8h.5",
  plug: "M6 2v3M10 2v3M4 5h8v3a4 4 0 01-8 0zM8 12v2",
  branch: "M4 14V9c0-2 4-3 4-5M12 14V9c0-2-4-3-4-5M8 4V2M2.5 10.5L4 9l1.5 1.5", search: "M7 2.5a4.5 4.5 0 100 9 4.5 4.5 0 000-9zM10.3 10.3L14 14",
  filter: "M2 4.5h12M4 8h8M6 11.5h4", sliders: "M2 4.5h7M12 4.5h2M2 11.5h2M7 11.5h7M10.5 3v3M5.5 10v3",
  list: "M5.5 4h8.5M5.5 8h8.5M5.5 12h8.5M2 4h.5M2 8h.5M2 12h.5", columns: "M2 3h12v10H2zM6 3v10M10 3v10",
  send: "M14 2L2 7l5 2 2 5zM14 2L7 9", refresh: "M13 6.5A5.2 5.2 0 003.5 5M3 9.5A5.2 5.2 0 0012.5 11M3.5 2v3h3M12.5 14v-3h-3",
  "split-right": "M2 3h12v10H2zM8 3v10", "split-down": "M2 3h12v10H2zM2 8h12",
  zoom: "M9 3h4v4M13 3L9.5 6.5M7 13H3V9M3 13l3.5-3.5", unzoom: "M9.5 2.5v4h4M9.5 6.5L13 3M6.5 13.5v-4h-4M6.5 9.5L3 13",
  history: "M8 2.5a5.5 5.5 0 11-5.3 7M2.5 3.5v3.5H6M8 5v3l2.5 1.5",
  flag: "M3.5 14V2.5h8l-1.5 3 1.5 3h-8", person: "M8 1.8a6.2 6.2 0 100 12.4A6.2 6.2 0 008 1.8zM8 4.8a2 2 0 100 4 2 2 0 000-4zM4 12.5c1-3 7-3 8 0",
  folder: "M1.5 4h4.5l1.5 1.5h7v7h-13z", doc: "M4 2h5l3 3v9H4zM9 2v3h3", trash: "M3 4.5h10M6 4V2.5h4V4M4.5 4.5l.5 9h6l.5-9",
  copy: "M5.5 5.5h8v8h-8zM10.5 5.5V2.5h-8v8h3", play: "M4.5 3l8 5-8 5z", asterisk: "M8 3v10M3.7 5.5l8.6 5M12.3 5.5l-8.6 5",
  estimate: "M8 2a6 6 0 100 12A6 6 0 008 2z", more: "M3.5 8h.1M8 8h.1M12.5 8h.1", external: "M6.5 3.5H3v9.5h9.5V9.5M9.5 2.5h4v4M13.5 2.5L7.5 8.5",
  computer: "M2.5 3h11v8h-11zM6 14h4M8 11v3", blocked: "M8 2.5a5.5 5.5 0 100 11 5.5 5.5 0 000-11zM4.2 4.2l7.6 7.6",
  newfile: "M4 2h5l3 3v4M9 2v3h3M4 2v12h4M12 10.5v4M10 12.5h4", newfolder: "M7 13H1.5V4h4.5l1.5 1.5h7V9M12 10v4M10 12h4",
  collapse: "M13.5 2.5L9.5 6.5M9.5 3.5v3h3M2.5 13.5l4-4M3.5 9.5h3v3", indent: "M2 3.5h12M6 8h8M6 12.5h8M2.5 8h.5M2.5 12.5h.5",
  braces: "M6 2.5c-3 0-1 5.5-3.5 5.5 2.500 0 .5 5.500 3.500 5.500M10 2.500c3 0 1 5.500 3.500 5.500-2.500 0-.500 5.500-3.500 5.500",
  lines: "M2 3.5h12M2 6.5h9M2 9.5h12M2 12.5h9", hash: "M6 2.5l-1.5 11M11.5 2.5L10 13.5M2.5 5.5h11M2.5 10.5h11",
  image: "M2.5 3h11v10h-11zM3 11l3.5-3.500 3 3 1.500-1.500 2.500 2.500M10.500 5.500h.5", lock: "M4 7.500h8v6H4zM5.500 7.500V5a2.500 2.500 0 015 0v2.500",
  plusminus: "M8 2.500v7M4.500 6h7M4.500 13h7", undo: "M5.500 3L2.500 6l3 3M2.500 6h7a4 4 0 010 8H7",
  eye: "M1.5 8c3.500-6 9.500-6 13 0-3.500 6-9.500 6-13 0zM8 6a2 2 0 100 4 2 2 0 000-4z", inbox: "M2.500 9.500v4h11v-4h-3l-1 1.500h-3l-1-1.500zM8 1.500v6M5.500 5L8 7.500 10.500 5",
  hammer: "M9.500 2.500l4 4-2 2-4-4zM8.500 7L2.500 13", pencil: "M3 13l1-3.500 7.500-7.500 2.500 2.500L6.500 12z", zap: "M9 1.500L3.500 9H8l-1 5.500L12.500 7H8z",
  box: "M8 1.800l5.500 3v6.400l-5.500 3-5.500-3V4.800zM2.500 4.800L8 8l5.500-3.200M8 8v6", commit: "M8 2.500a5.500 5.500 0 100 11 5.500 5.500 0 000-11zM8 6.500a1.500 1.500 0 100 3 1.500 1.500 0 000-3z",
  circle: "M8 3a5 5 0 100 10A5 5 0 008 3z", "plus-circle": "M8 2a6 6 0 100 12A6 6 0 008 2zM8 5v6M5 8h6", "minus-circle": "M8 2a6 6 0 100 12A6 6 0 008 2zM5 8h6",
  palette: "M8 2a6 6 0 100 12c1.500 0 1.500-1 1-2s0-2 1.500-2H12.500A1.500 1.500 0 0014 8.500C14 4.500 11.500 2 8 2zM5 7.500h.1M7 5h.1M10 5h.1",
  keyboard: "M1.500 4h13v8h-13zM4 6.500h.1M6.500 6.500h.1M9 6.500h.1M11.500 6.500h.1M5 9.500h6", bell: "M3.500 11.500c1.500-1.500 1-4 1.500-5.500a3 3 0 016 0c.500 1.500 0 4 1.500 5.500zM6.500 13.500h3",
  calendar: "M2.5 3.5h11v10h-11zM2.5 6.5h11M5.5 2v3M10.5 2v3",
};
export type IconName = keyof typeof paths;

export function icon(name: IconName, className = ""): SVGSVGElement {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", "0 0 16 16");
  svg.setAttribute("aria-hidden", "true");
  svg.setAttribute("class", `icon ${className}`);
  const path = document.createElementNS(ns, "path");
  path.setAttribute("d", paths[name]);
  svg.append(path);
  return svg;
}
