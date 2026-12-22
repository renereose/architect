import { invoke } from "@tauri-apps/api/core";
import { type Tab, type View, app } from "./app";
import { type Project, type Task, blockers, isOpen, ref } from "./model";
import { openPanel, panelsOf } from "./plugins";
import { type Scan, isClaude, openPort, poller, replace, scan } from "./runtime";
import * as terminals from "./terminals";
import { button, count, element } from "./ui";
import "./overview.css";

interface Git {
  branch: string;
  ahead: number;
  behind: number;
  files: { mark: string; path: string }[];
  commits: { hash: string; author: string; when: string; subject: string }[];
}
interface Cycle {
  id: string;
  name: string;
  start?: string;
  end?: string;
  record?: unknown;
}

/** What has to be read from the computer; the rest is in the window already. */
interface Now {
  git: Git | null;
  gitError: string;
  runtime: Scan | null;
}

const seen = new Map<string, Now>();
let project: Project;
const box = element("div", "", "overview-columns");
let drawn = "";

interface Row {
  key: string;
  title: string;
  detail?: string;
  note?: string;
  open?: () => unknown;
}

function row({ key, title, detail, note, open }: Row) {
  const b = open ? button("", open, "overview-row") : element("div", "", "overview-row");
  b.dataset.key = `overview-${key}`;
  b.title = title;
  const text = element("span", "", "overview-text");
  text.append(element("span", title));
  if (detail) text.append(element("small", detail));
  b.append(text);
  if (note) b.append(element("small", note));
  return b;
}

function card(title: string, n: number, to: Tab | null, nodes: Node[]) {
  const section = element("section", "", "overview-card");
  const heading = element("h3");
  const label = n ? `${title} ${n}` : title;
  if (to) {
    const b = button(`${label} ›`, () => app.select(project.id, to));
    b.dataset.key = `overview-to-${title}`;
    heading.append(b);
  } else heading.textContent = label;
  section.append(heading, ...nodes);
  return section;
}

const quiet = (text: string) => element("p", text, "overview-quiet");

/** The first `shown` rows, and how many more there are. */
function cut(rows: Row[], shown: number, to: Tab) {
  const list = rows.slice(0, shown).map(row);
  if (rows.length > shown) list.push(row({ key: `more-${rows[0].key}`, title: `${rows.length - shown} more`, open: () => app.select(project.id, to) }));
  return list;
}

function progress(done: number, total: number, text: string) {
  const label = element("label", "", "overview-progress");
  const bar = element("progress");
  bar.max = total;
  bar.value = done;
  label.append(element("small", text), bar);
  return label;
}

const day = (date: string | Date) => new Date(date).setHours(0, 0, 0, 0);

/** The first cycle that is not finished, as CycleRules.swift has it. */
function activeCycle(p: Project) {
  return (p.cycles as Cycle[] | undefined)?.find((c) => {
    if (c.record) return false;
    if (c.start && c.end) return day(new Date()) <= day(c.end);
    const tasks = p.tasks.filter((t) => t.cycle === c.id);
    return !tasks.length || tasks.some(isOpen);
  });
}

function ago(date: string) {
  const minutes = Math.round((Date.parse(date) - Date.now()) / 60000);
  const format = new Intl.RelativeTimeFormat("en", { numeric: "auto" });
  if (Math.abs(minutes) < 60) return format.format(minutes, "minute");
  if (Math.abs(minutes) < 60 * 24) return format.format(Math.round(minutes / 60), "hour");
  return format.format(Math.round(minutes / 60 / 24), "day");
}

function cards(p: Project, now: Now | undefined) {
  const to = (tab: Tab) => () => app.select(p.id, tab);
  const tasks = (status: string) => p.tasks.filter((t) => t.status === status);
  const taskRow = (t: Task, note: string, detail?: string): Row => ({ key: t.id, title: t.title, detail, note, open: to("Tasks") });
  const loading = (text: string) => quiet(now ? text : "Loading…");

  const decisions = p.decisions.filter((d) => d.status === "proposed");
  const review = tasks("review");
  const inbox = tasks("inbox");
  const waiting = [
    ...cut(decisions.map((d) => ({ key: d.id, title: d.title, detail: d.rationale, note: "Decide", open: to("Decisions") })), 5, "Decisions"),
    ...cut(review.map((t) => taskRow(t, "Review")), 5, "Tasks"),
    ...cut(inbox.map((t) => taskRow(t, "New from an agent")), 5, "Tasks"),
  ];

  const running = terminals.all(p.id).map((t) => ({ key: t.id, title: t.name, open: () => app.showTerminal(t.id) }));

  const work: Node[] = [];
  const cycle = activeCycle(p);
  if (cycle) {
    const mine = p.tasks.filter((t) => t.cycle === cycle.id && t.status !== "canceled");
    const done = mine.filter((t) => t.status === "done").length;
    const left = cycle.start && cycle.end && day(cycle.start) <= Date.now() ? Math.max(0, Math.round((day(cycle.end) - day(new Date())) / 86400000) + 1) : null;
    work.push(progress(done, mine.length || 1, `${cycle.name} · ${done} of ${mine.length} done${left === null ? "" : ` · ${count(left, "day")} left`}`));
  }
  const done = tasks("done").length;
  const blocked = p.tasks.filter((t) => isOpen(t) && blockers(p, t).length);
  if (!p.tasks.length) work.push(quiet("No tasks yet."));
  else work.push(progress(done, p.tasks.length, `${done} of ${p.tasks.length} done · ${tasks("ready").length} ready to start`));
  work.push(...cut(tasks("dev").map((t) => taskRow(t, "In dev")), 5, "Tasks"));
  work.push(...cut(blocked.map((t) => ({ ...taskRow(t, "Blocked", `by ${blockers(p, t).map((b) => ref(p, b)).join(", ")}`), key: `blocked-${t.id}` })), 5, "Tasks"));

  const activity = p.tasks
    .flatMap((t) => (t.activity ?? []).map((a) => ({ t, a })))
    .sort((x, y) => y.a.date.localeCompare(x.a.date))
    .slice(0, 6)
    .map(({ t, a }, i) => row({ key: `activity-${i}`, title: t.title, detail: `${a.who} ${a.what}`, note: ago(a.date), open: to("Tasks") }));

  const git = now?.git;
  const files = git?.files ?? [];
  const changes: Node[] = cut(
    files.map((f) => ({ key: f.path, title: f.path, note: f.mark === "D" ? "Deleted" : f.mark === "??" ? "New" : "", open: to("Code") })),
    8,
    "Code",
  );
  if (!files.length) changes.push(loading(now?.gitError || (git ? "Everything is committed." : "Not a git repository.")));
  const sync = [git?.ahead ? `${git.ahead} to push` : "", git?.behind ? `${git.behind} to pull` : ""].filter(Boolean).join(" · ");
  if (sync) changes.push(quiet(sync));

  const scanned = now?.runtime;
  // Not the computer's other servers: they say nothing about this project.
  const servers = [
    ...(scanned?.containers.filter((c) => c.running) ?? []).map((c) => ({ key: c.id, title: c.name, detail: c.command, port: c.ports[0], other: "Docker" })),
    ...(scanned && !scanned.everywhere ? scanned.servers.filter((s) => !isClaude(s)) : []).map((s) => ({ key: String(s.pid), title: s.name, detail: s.command, port: s.ports[0], other: "Local" })),
  ].map((s) => ({ ...s, note: s.port ? `Open :${s.port}` : s.other, open: s.port ? () => openPort(s.port) : to("Runtime") }));
  const runs: Node[] = cut(servers, 6, "Runtime");
  if (!servers.length) runs.push(loading(scanned?.everywhere ? "No containers are running. The Runtime tab lists this computer's servers." : "No servers or containers are running."));

  const facts = [
    row({ key: "folder", title: p.worktree ?? p.path, note: "Show", open: () => invoke("reveal", { path: p.worktree ?? p.path }) }),
    ...(git ? [row({ key: "branch", title: git.branch, note: "Branch" })] : []),
    quiet([count(p.tasks.filter(isOpen).length, "open task"), count(p.decisions.length, "decision"), count(p.milestones?.length ?? 0, "milestone")].join(" · ")),
  ];

  return [
    card("Needs you", decisions.length + review.length + inbox.length, decisions.length ? "Decisions" : "Tasks", waiting.length ? waiting : [quiet("Nothing is waiting for you.")]),
    card("Terminals", running.length, "Sessions", running.length ? cut(running, 6, "Sessions") : [quiet("No terminal is open in this project.")]),
    card("Tasks", p.tasks.filter(isOpen).length, "Tasks", work),
    card("Uncommitted changes", files.length, "Code", changes),
    card("Running", servers.length, "Runtime", runs),
    ...(git?.commits.length
      ? [card("Latest commits", 0, null, git.commits.map((c) => row({ key: c.hash, title: c.subject, detail: `${c.hash} · ${c.author} · copies the hash`, note: c.when, open: () => navigator.clipboard.writeText(c.hash) })))]
      : []),
    ...(activity.length ? [card("Recent activity", 0, "Tasks", activity)] : []),
    card("Project", 0, null, facts),
    ...panelsOf(p, "overview").map(({ plugin, panel }) =>
      card(panel.title, 0, null, [row({ key: `panel-${plugin.name}-${panel.id}`, title: "Open panel", note: plugin.title, open: () => openPanel(plugin, panel, p) })])),
  ];
}

function draw() {
  const made = cards(project, seen.get(project.id));
  const now = made.map((c) => c.outerHTML).join("");
  if (now === drawn && box.childElementCount) return;
  drawn = now;
  replace(box, made);
}

const poll = poller(
  async (id): Promise<Now> => {
    const [git, runtime] = await Promise.allSettled([invoke<Git | null>("runtime_git", { id }), scan(id)]);
    return {
      git: git.status === "fulfilled" ? git.value : null,
      gitError: git.status === "rejected" ? String(git.reason) : "",
      runtime: runtime.status === "fulfilled" ? runtime.value : null,
    };
  },
  (id, found) => {
    if (id !== project.id || !found) return;
    seen.set(id, found);
    draw();
  },
);

export const overview: View = {
  show(p, host) {
    if (p.id !== project?.id) drawn = ""; // two projects can look alike, and the buttons know whose they are
    project = p;
    if (!box.isConnected) host.append(box);
    draw();
    poll.show(p.id);
  },
  hide: () => poll.hide(),
};
