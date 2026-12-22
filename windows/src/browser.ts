import type { View } from "./app";
import { type Scan, isClaude, openPort, poller, replace, scan } from "./runtime";
import { remote, tell } from "./remote";
import { onSettings, setting } from "./settings";
import { button, element, fail, run } from "./ui";
import "./browser.css";

/** Pages show in a window of their own, not in a frame: see runtime.rs. */
function address(text: string): string | null {
  const t = text.trim();
  if (!t) return null;
  if (/^\d+$/.test(t)) return `http://localhost:${t}`;
  if (/^https?:\/\//i.test(t)) return t;
  return /^(localhost|127\.|0\.0\.0\.0|\[::1\])/.test(t) ? `http://${t}` : `https://${t}`;
}

const typed = new Map<string, string>();
const seen = new Map<string, Scan>();
let project = "";
const form = element("form", "", "browser-bar");
const input = element("input");
input.placeholder = "Type an address or a port";
input.setAttribute("aria-label", "Address or port");
input.spellcheck = false;
const links = element("div");
let drawn = "";

function go(text: string) {
  const url = address(text);
  if (!url) return void input.focus();
  if (/\s/.test(url)) return void fail(`${text} is not a web address.`);
  return run("browser_go", { url });
}

input.oninput = () => typed.set(project, input.value);
form.onsubmit = (e) => {
  e.preventDefault();
  go(input.value);
};
const act = (action: string, label: string, sign: string) => {
  const b = button(sign, () => run("browser_do", { action }));
  b.title = label;
  b.setAttribute("aria-label", label);
  return b;
};

/** The page the window is on, else the one typed. */
async function openOutside() {
  const url = (await run<string | null>("browser_url")) ?? address(input.value);
  if (url) await run("open_url", { url });
  else input.focus();
}

form.append(
  act("back", "Back", "←"),
  act("forward", "Forward", "→"),
  act("reload", "Reload", "⟳"),
  input,
  element("button", "Go", "primary"),
  button("Open in default browser", openOutside),
);

function draw() {
  const found = seen.get(project);
  const ports = found
    ? [...found.servers.filter((s) => !isClaude(s)), ...found.containers.filter((c) => c.running)].flatMap((s) => s.ports.map((port) => ({ name: s.name, port })))
    : [];
  const home = setting("browser.homePage", "");
  if (remote) return overlay(ports);
  const now = JSON.stringify([!!found, ports, home]);
  if (now === drawn) return;
  drawn = now;
  const row = element("div", "", "row");
  for (const { name, port } of ports) {
    const b = button(`${name} :${port}`, () => openPort(port));
    b.dataset.key = `${name}-${port}`;
    row.append(b);
  }
  const nodes: Node[] = [];
  if (home) nodes.push(button(`Home page: ${home}`, () => go(home)));
  nodes.push(element("h3", found?.everywhere ? "Running servers on this computer" : "Running servers"));
  nodes.push(ports.length ? row : element("p", found ? "Start a server in this project: its port shows up here." : "Loading…", "browser-note"));
  replace(links, nodes);
}

/** On a Mac its own browser goes over this tab, and reaches these servers through the connection. */
function overlay(servers: { name: string; port: number }[]) {
  const top = form.parentElement?.getBoundingClientRect().top ?? 0;
  tell({ browser: { project, top, servers } });
}
if (remote) addEventListener("resize", () => form.offsetParent && draw());

const poll = poller(scan, (id, found) => {
  if (id !== project || !found) return;
  seen.set(id, found);
  draw();
});
onSettings(draw);

export const browser: View = {
  show(p, host) {
    if (!host.firstChild) {
      host.classList.add("browser");
      host.append(form, element("p", "Pages open in Architect's browser window.", "browser-note"), links);
    }
    if (p.id !== project) {
      project = p.id;
      input.value = typed.get(p.id) ?? "";
    }
    draw();
    poll.show(p.id);
  },
  hide() {
    poll.hide();
    tell({ browser: null });
  },
};
