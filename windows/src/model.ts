/** The parts of projects.json shown here; see Sources/Architect/Core/Models.swift for all of it. */
export interface Task {
  id: string;
  title: string;
  status: string;
  number: number;
  detail?: string;
  priority?: string;
  labels?: string[];
  source?: string;
  parent?: string;
  cycle?: string;
  milestone?: string;
  relations?: { kind: string; task: string }[];
  activity?: { date: string; who: string; what: string; comment?: string }[];
  session?: { id: string; name: string };
}

export interface Decision {
  id: string;
  title: string;
  rationale?: string;
  status?: string;
  source?: string;
}

export interface Project {
  id: string;
  key: string;
  name: string;
  path: string;
  worktree?: string;
  tasks: Task[];
  decisions: Decision[];
  cycles?: { id: string; name: string }[];
  milestones?: { id: string; name: string }[];
}

export const statuses: [string, string][] = [
  ["inbox", "From agents"],
  ["backlog", "Backlog"],
  ["ready", "Ready"],
  ["dev", "In dev"],
  ["review", "Review"],
  ["done", "Done"],
  ["canceled", "Canceled"],
];
export const priorities = ["none", "low", "medium", "high", "urgent"];

export const isOpen = (t: Task) => t.status !== "done" && t.status !== "canceled";
export const ref = (p: Project, t: Task) => `${p.key}-${t.number}`;
export const canSend = (t: Task) => ["inbox", "backlog", "ready"].includes(t.status);
/** The open tasks that block it. */
export const blockers = (p: Project, t: Task) =>
  p.tasks.filter((b) => isOpen(b) && b.relations?.some((r) => r.kind === "blocks" && r.task === t.id));
