import type { View } from "./app";
import { type Scan, isClaude, openPort, poller, replace, scan } from "./runtime";
import { remote, tell } from "./remote";
import { onSettings, setting } from "./settings";
import { type IconName, icon } from "./icons";
import { element, emptyState, fail, iconButton, run } from "./ui";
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
const links = element("div", "", "browser-body");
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
const act = (action: string, label: string, sign: IconName) => iconButton(sign, label, () => run("browser_do", { action }));

/** The page the window is on, else the one typed. */
async function openOutside() {
  const url = (await run<string | null>("browser_url")) ?? address(input.value);
  if (url) await run("open_url", { url });
  else input.focus();
}

const field = element("div", "", "browser-address");
const running = element("select");
running.setAttribute("aria-label", "Running servers");
running.onchange = () => {
  openPort(Number(running.value));
  running.selectedIndex = 0;
};
field.append(icon("globe"), input, running);
form.append(act("back", "Back", "left"), act("forward", "Forward", "right"), act("reload", "Reload", "refresh"), field, iconButton("external", "Open in your default browser", openOutside));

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
  running.replaceChildren(new Option(`${ports.length} running`, ""), ...ports.map(({ name, port }) => new Option(`${name} :${port}`, `${port}`)));
  running.hidden = !ports.length;
  const first = ports[0];
  const hint = emptyState(
    "globe",
    "Type an address, or start a server in this project: its port shows up here. Pages open in Architect's browser window.",
    home ? [`Home page: ${home}`, () => go(home)] : first && [`Open ${first.name} :${first.port}`, () => openPort(first.port)],
  );
  replace(links, [hint]);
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
      host.append(form, links);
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
