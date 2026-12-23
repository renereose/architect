import { graph, paint, place, scanned, svg } from "./graph";
import { button, count, element, emptyState } from "./ui";

interface Agent {
  id: string;
  name: string;
  model: string;
  brief: string;
  result: string;
  started: string;
  ended: string;
  finished: boolean;
  input: number;
  output: number;
  cacheRead: number;
  cacheWrite: number;
}
export interface Run {
  id: string;
  title: string;
  main: Agent;
  agents: Agent[];
}
interface Data {
  sessions: { id: string; title: string; modified: number }[];
  run: Run | null;
}

/** The chosen session of each project; without one the newest is shown. */
const chosen = new Map<string, string>();

const W = 184;
const H = 80;
const GAP = 24;
const DOWN = 44;
const PAD = 24;

const shown = (a: Agent) => a.input + a.output + a.cacheWrite;
export const tokens = (n: number) => (n < 1000 ? `${n}` : n < 1_000_000 ? `${Math.round(n / 1000)}k` : `${(n / 1_000_000).toFixed(1)}M`);
const time = (date: string) => (date ? new Date(date).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }) : "");

/** "claude-sonnet-5-5" -> "Sonnet 5.5" */
export function model(id: string) {
  const [first, family, ...rest] = id.split("-");
  if (first !== "claude" || !rest.length) return id;
  const version = rest.filter((n) => /^\d{1,3}$/.test(n)).join(".");
  return `${family[0].toUpperCase()}${family.slice(1)} ${version}`.trim();
}

export function duration(a: Agent) {
  if (!a.started) return "";
  const n = Math.max(0, Math.floor(((a.finished && a.ended ? Date.parse(a.ended) : Date.now()) - Date.parse(a.started)) / 1000));
  return n < 60 ? `${n}s` : n < 3600 ? `${Math.floor(n / 60)}m` : `${Math.floor(n / 3600)}h ${Math.floor((n % 3600) / 60)}m`;
}

export const runs = scanned<Data>(
  "agent_runs",
  3000,
  (p) => ({ id: p.id, session: chosen.get(p.id) ?? null }),
  (p, host, again) => {
    let selected: string | null = null;
    let last = "";
    let data: Data;
    const expanded = new Set<string>();

    const root = element("div", "", "g-runs");
    const empty = emptyState("runs", "No Claude sessions found for this folder yet.");
    const title = element("h3");
    const about = element("small");
    const sessions = element("select");
    sessions.setAttribute("aria-label", "Session");
    sessions.onchange = () => {
      chosen.set(p.id, sessions.value);
      again();
    };
    const head = element("div", "", "g-head");
    head.append(title, about, element("span", "", "space"), sessions);
    const drawing = element("div", "", "g-fill");
    const messages = element("div", "", "g-messages");
    const body = element("div", "", "g-body");
    body.append(drawing, messages);
    root.append(head, body);
    host.append(empty, root);

    const node = (a: Agent) => {
      const b = button("", () => ((selected = selected === a.id ? null : a.id), draw(data)), "g-node g-run");
      b.dataset.key = `run-${a.id}`;
      b.classList.toggle("done", a.finished);
      b.setAttribute("aria-pressed", String(selected === a.id));
      const who = a.model ? `${model(a.model)} · ` : "";
      const line = `${who}${tokens(shown(a))} tokens · ${a.finished ? "done" : "working"} ${duration(a)}`;
      b.title = `${a.name}\n${line}`;
      b.append(element("strong", a.name), element("small", line));
      return b;
    };

    /** Main session on top, subagents below in rows of as many as fit (at most 4), joined by a bus line. */
    const tree = (run: Run, per: number) => {
      const rows = [];
      for (let i = 0; i < run.agents.length; i += per) rows.push(run.agents.slice(i, i + per));
      const wide = (n: number) => n * W + (n - 1) * GAP;
      const width = Math.max(drawing.clientWidth - 2, wide(Math.max(1, ...rows.map((r) => r.length))) + PAD * 2);
      const middle = width / 2;
      const wires: Node[] = [];
      const nodes = [place(node(run.main), middle - W / 2, PAD, W, H)];
      let y = PAD + H;
      for (const row of rows) {
        const left = middle - wide(row.length) / 2;
        const centre = (i: number) => left + i * (W + GAP) + W / 2;
        const bus = y + DOWN / 2;
        const stems = row.map((_, i) => `M${centre(i)} ${bus}v${DOWN / 2}`).join("");
        wires.push(svg("path", { d: `M${middle} ${y}V${bus}M${centre(0)} ${bus}H${centre(row.length - 1)}${stems}`, class: "g-wire" }));
        nodes.push(...row.map((a, i) => place(node(a), centre(i) - W / 2, y + DOWN, W, H)));
        y += DOWN + H;
      }
      return graph("run", width, y + PAD, wires, nodes);
    };

    const list = (run: Run) => {
      const all = [run.main, ...run.agents];
      const lines: { key: string; route: string; text: string; at: string; kind: string }[] = [];
      for (const a of all.filter((a) => !selected || selected === a.id)) {
        const main = a === run.main;
        const add = (kind: string, route: string, text: string, at: string) => {
          if (text) lines.push({ key: `${a.id} ${kind === "brief" ? "brief" : "result"}`, route, text, at, kind });
        };
        add("brief", main ? "You → Main" : `Main → ${a.name}`, a.brief, a.started);
        add(a.finished ? "result" : "running", main ? "Main → You" : `${a.name} → Main`, a.result, a.ended);
      }
      lines.sort((a, b) => (a.at || "~").localeCompare(b.at || "~"));

      const out: Node[] = [element("h3", "Messages")];
      const one = all.find((a) => a.id === selected);
      if (one) {
        out.push(element("small", `${one.name}: input ${tokens(one.input)} · output ${tokens(one.output)} · cache write ${tokens(one.cacheWrite)} · cache read ${tokens(one.cacheRead)}`));
      }
      const scroll = element("div", "", "g-scroll");
      scroll.dataset.scroll = "messages";
      for (const m of lines) {
        const item = element("div", "", "g-message");
        item.tabIndex = 0;
        item.role = "button";
        item.dataset.key = `message-${m.key}`;
        item.setAttribute("aria-expanded", String(expanded.has(m.key)));
        const toggle = () => {
          if (!expanded.delete(m.key)) expanded.add(m.key);
          item.setAttribute("aria-expanded", String(expanded.has(m.key)));
        };
        item.onclick = () => String(getSelection()) || toggle();
        item.onkeydown = (e) => {
          if (e.key === "Enter" || e.key === " ") (e.preventDefault(), toggle());
        };
        item.append(element("span", m.route, "g-route"), element("span", m.text, "g-text"), element("small", `${time(m.at)} · ${m.kind}`));
        scroll.append(item);
      }
      out.push(scroll);
      return out;
    };

    function draw(next: Data) {
      data = next;
      const run = data.run;
      empty.hidden = !!run;
      root.hidden = !run;
      if (!run) return;
      if (run.id !== last) {
        last = run.id;
        selected = null;
        expanded.clear();
      }
      const all = [run.main, ...run.agents];
      const models = new Set(all.map((a) => a.model).filter(Boolean)).size;
      const started = run.main.started ? `started ${time(run.main.started)} · ` : "";
      title.textContent = `Run: ${run.title}`;
      title.title = run.title;
      about.textContent = `${started}${count(run.agents.length, "subagent")} · ${count(models, "model")} · ${tokens(all.reduce((n, a) => n + shown(a), 0))} tokens`;
      paint(sessions, data.sessions, () =>
        data.sessions.map((s) => {
          const when = new Date(s.modified).toLocaleString([], { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
          const option = element("option", `${s.title} · ${when}`);
          option.value = s.id;
          return option;
        }),
      );
      sessions.value = run.id;
      const per = Math.max(1, Math.min(4, Math.floor((drawing.clientWidth - PAD * 2 + GAP) / (W + GAP))));
      // Running agents count their time, so it is part of what is shown.
      paint(drawing, [run, selected, per, drawing.clientWidth, all.map(duration)], () => [tree(run, per)]);
      paint(messages, [run, selected], () => list(run));
    }
    return draw;
  },
);
