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
  createdAt?: string;
  updatedAt?: string;
  /** Who does it: missing is no one, "@me" the owner, "" plain Claude, "/work" a command, else an agent. */
  assignee?: string;
  estimate?: number;
  /** The start of the day it is due, as an ISO date. */
  dueDate?: string;
  agentKey?: string;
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
  cycles?: Cycle[];
  milestones?: Milestone[];
  cycleSettings?: { weeks?: number; startWeekday?: number; cooldownDays?: number; ahead?: number; autoAdd?: boolean };
  taskViews?: SavedView[];
  taskBoard?: BoardState;
}

/** With dates it is a sprint that ends on its end date; without, a wave that ends when its tasks are done. */
export interface Cycle {
  id: string;
  name: string;
  goal?: string;
  start?: string;
  end?: string;
  startIDs?: string[];
  record?: { ended: string; planned: number; added: number; completed: number; rolledOver: number };
}

export interface Milestone {
  id: string;
  name: string;
  detail?: string;
  target?: string;
}

export interface ViewOptions {
  layout: string;
  group: string;
  subgroup?: string;
  order: string;
  shown: string[];
  showEmptyGroups: boolean;
  completed: string;
  showCanceled: boolean;
}

export type Filters = { values: Record<string, string[]> };

export interface SavedView {
  id: string;
  name: string;
  filters: Filters;
  options: ViewOptions;
}

export interface BoardState {
  view?: string;
  filters: Filters;
  options: ViewOptions;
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
