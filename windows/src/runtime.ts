import { invoke } from "@tauri-apps/api/core";
import type { View } from "./app";
import type { Project } from "./model";
import { button, confirm, element, run } from "./ui";
import "./runtime.css";

export interface Container {
  id: string;
  name: string;
  command: string;
  status: string;
  running: boolean;
  ports: number[];
}
export interface Server {
  pid: number;
  name: string;
  command: string;
  meta: string;
  ports: number[];
}
export interface Scan {
  containers: Container[];
  docker: string | null;
  servers: Server[];
  local: string | null;
  /** The servers are all of the computer's, not only the project's (Windows). */
  everywhere: boolean;
}

export const scan = (id: string) => invoke<Scan>("runtime", { id });
/** Claude Code listens on a port of its own that is not a page. */
export const isClaude = (s: Server) => /^claude(\.exe)?$/i.test(s.name);
export const openPort = (port: number) => run("browser_go", { url: `http://localhost:${port}` });

/** Loads for the shown project now and every few seconds until hidden. A late answer for another project is dropped. */
export function poller<T>(load: (id: string) => Promise<T>, draw: (id: string, data: T | null, error: string) => void) {
  let id = "";
  let turn = 0;
  let timer: ReturnType<typeof setTimeout> | undefined;
  const refresh = async () => {
    const mine = ++turn;
    const of = id;
    clearTimeout(timer);
    const [data, error] = await load(of).then(
      (d): [T | null, string] => [d, ""],
      (e): [T | null, string] => [null, String(e)],
    );
    if (mine !== turn) return;
    draw(of, data, error);
    timer = setTimeout(refresh, 5000);
  };
  return {
    refresh,
    show(next: string) {
      if (next === id) return;
      id = next;
      refresh();
    },
    hide() {
      id = "";
      turn++;
      clearTimeout(timer);
    },
  };
}

/** Puts new content in, keeping the keyboard where it was. */
export function replace(box: HTMLElement, nodes: Node[]) {
  const key = box.contains(document.activeElement) ? (document.activeElement as HTMLElement).dataset.key : undefined;
  box.replaceChildren(...nodes);
  if (key) box.querySelector<HTMLElement>(`[data-key="${CSS.escape(key)}"]`)?.focus();
}

function action(label: string, key: string, run: () => unknown) {
  const b = button(label, async () => {
    b.disabled = true;
    await run();
    b.disabled = false;
  });
  b.dataset.key = key;
  return b;
}

const logs = element("dialog", "", "runtime-logs");
const logsTitle = element("h3");
const logsText = element("pre");
logsText.tabIndex = 0;
logs.append(logsTitle, logsText, button("Close", () => logs.close()));
document.body.append(logs);

async function showLogs(id: string, c: Container) {
  logsTitle.textContent = c.command;
  logsText.textContent = "Loading…";
  logs.dataset.of = c.id;
  logs.showModal();
  const text = await invoke<string>("runtime_logs", { id, container: c.id }).catch(String);
  if (logs.dataset.of !== c.id) return;
  logsText.textContent = text;
  logsText.scrollTop = logsText.scrollHeight;
}

function card(name: string, origin: string, command: string, meta: string, ports: number[], buttons: HTMLElement[]) {
  const box = element("article", "", "runtime-card");
  const head = element("div", "", "runtime-head");
  head.append(element("h3", name), element("small", origin));
  const line = element("div", "", "row");
  for (const port of ports) {
    const open = action(`:${port}`, `port-${name}-${port}`, () => openPort(port));
    open.title = `Open http://localhost:${port}`;
    line.append(open);
  }
  line.append(element("small", meta));
  const actions = element("div", "", "row");
  actions.append(...buttons);
  box.append(head, element("code", command), line, actions);
  return box;
}

const seen = new Map<string, Scan>();
let project: Project;
const top = element("div", "", "runtime-top");
const body = element("div");
let drawn = "";

function draw(id: string, error = "") {
  const found = seen.get(id);
  const now = JSON.stringify([id, found, error]);
  if (now === drawn) return;
  drawn = now;
  const note = (text: string, className = "runtime-note") => element("p", text, className);
  if (!found) return replace(body, [note(error || "Loading…", error ? "runtime-note blocked" : "runtime-note")]);

  const containers = found.containers.map((c) => {
    const does = (verb: string, label: string, ask: boolean) =>
      action(label, `${verb}-${c.id}`, async () => {
        if (ask && !(await confirm(`${label} ${c.name}?`, `The container ${c.command} is ${verb === "stop" ? "stopped" : "restarted"}.`, label))) return;
        await run("runtime_container", { id, container: c.id, verb });
        await poll.refresh();
      });
    const buttons = c.running ? [does("restart", "Restart", true), does("stop", "Stop", true)] : [does("start", "Start", false)];
    buttons.push(action("Logs", `logs-${c.id}`, () => showLogs(id, c)));
    return card(c.name, c.running ? "Docker" : "Stopped", c.command, c.status, c.ports, buttons);
  });
  const servers = found.servers.map((s) => {
    const stop = action("Stop", `stop-${s.pid}`, async () => {
      if (!(await confirm(`Stop ${s.name} (pid ${s.pid})?`, `The process listening on ${s.ports.map((p) => `:${p}`).join(", ")} is ended.`, "Stop"))) return;
      await run("runtime_stop", { id, pid: s.pid, name: s.name });
      await poll.refresh();
    });
    return card(s.name, "Local", s.command, s.meta, s.ports, [stop]);
  });
  const section = (title: string, cards: HTMLElement[], empty: string) => {
    const grid = element("div", "", "runtime-grid");
    grid.append(...cards);
    return [element("h3", title), ...(cards.length ? [grid] : [note(empty)])];
  };
  replace(body, [
    ...section("Containers", containers, found.docker ?? "No Compose containers from this folder."),
    ...section(
      found.everywhere ? "Local servers on this computer" : "Local servers",
      servers,
      found.local ?? (found.everywhere ? "Nothing is listening." : "No server runs in this folder."),
    ),
  ]);
}

const poll = poller(scan, (id, found, error) => {
  if (id !== project.id) return;
  if (found) seen.set(id, found);
  draw(id, error);
});

export const runtime: View = {
  show(p, host) {
    project = p;
    if (!host.firstChild) {
      host.classList.add("runtime");
      top.append(element("span", "", "space"), action("Refresh", "runtime-refresh", () => poll.refresh()));
      host.append(top, body);
    }
    draw(p.id);
    poll.show(p.id);
  },
  hide() {
    poll.hide();
    logs.close();
  },
};
