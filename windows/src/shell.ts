import { getVersion } from "@tauri-apps/api/app";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { update, type Release } from "./pure";
import { remote } from "./remote";
import { setting } from "./settings";
import { button, element, find, run } from "./ui";

/** The sidebar: its width and whether it is shown, both remembered. */
let changed = () => {};
export function toggleSidebar() {
  localStorage.setItem("sidebarHidden", document.body.classList.toggle("nosidebar") ? "1" : "");
  changed();
}

export function setupSidebar(redraw: () => unknown) {
  changed = () => void redraw();
  windowButtons();
  document.body.classList.toggle("nosidebar", !!localStorage.getItem("sidebarHidden"));
  const handle = find("#resize");
  const size = (width: number) => {
    const w = Math.min(Math.max(width, 180), 420);
    document.body.style.setProperty("--sidebar", `${w}px`);
    handle.setAttribute("aria-valuenow", String(w));
    localStorage.setItem("sidebarWidth", String(w));
  };
  size(Number(localStorage.getItem("sidebarWidth")) || 250);
  handle.onpointerdown = (e) => handle.setPointerCapture(e.pointerId);
  handle.onpointermove = (e) => {
    if (handle.hasPointerCapture(e.pointerId)) size(e.clientX);
  };
  handle.onkeydown = (e) => {
    const step = e.key === "ArrowLeft" ? -16 : e.key === "ArrowRight" ? 16 : 0;
    if (step) size(Number(handle.getAttribute("aria-valuenow")) + step);
  };
}

/** The window has no title bar on Windows (tauri.windows.conf.json), as the Mac app has none: the page draws its buttons. */
function windowButtons() {
  if (remote || !navigator.userAgent.includes("Windows")) return;
  document.body.classList.add("winchrome");
  const box = element("div", "", "window-buttons");
  const add = (label: string, d: string, action: () => unknown, className = "") => {
    const b = button("", action, className);
    b.title = label;
    b.tabIndex = -1;
    b.setAttribute("aria-label", label);
    b.innerHTML = `<svg viewBox="0 0 10 10" aria-hidden="true"><path d="${d}"/></svg>`;
    box.append(b);
  };
  add("Minimize", "M0 5h10", () => getCurrentWindow().minimize());
  add("Maximize", "M.5.5h9v9h-9z", () => getCurrentWindow().toggleMaximize());
  add("Close", "M0 0l10 10M10 0L0 10", () => getCurrentWindow().close(), "close");
  document.body.append(box);
}

/** Asks GitHub once a day for a newer Windows release. Nothing about the owner is sent. */
export async function checkForUpdates() {
  if (remote || !setting("general.checkForUpdates", true)) return;
  const day = new Date().toDateString();
  if (localStorage.getItem("updateChecked") !== day) {
    const answer = await fetch("https://api.github.com/repos/renereose/architect/releases?per_page=30", { credentials: "omit", referrerPolicy: "no-referrer" });
    if (!answer.ok) return;
    localStorage.setItem("releases", JSON.stringify(((await answer.json()) as Release[]).map(({ tag_name, html_url, draft, prerelease }) => ({ tag_name, html_url, draft, prerelease }))));
    localStorage.setItem("updateChecked", day);
  }
  const found = update(JSON.parse(localStorage.getItem("releases") ?? "[]"), await getVersion());
  if (!found || document.querySelector(".update")) return;
  const notice = element("div", "", "update");
  notice.setAttribute("role", "status");
  const close = button("×", () => notice.remove());
  close.setAttribute("aria-label", "Dismiss");
  notice.append(element("span", `Architect ${found.version} is out.`), button("Open release page", () => run("open_url", { url: found.url }), "primary"), close);
  document.body.append(notice);
}
