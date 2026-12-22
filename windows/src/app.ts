import type { Project, Task } from "./model";

/** The project tabs, in the Mac app's order. */
export const tabNames = ["Overview", "Tasks", "Sessions", "Code", "Browser", "Agent runs", "Skills & agents", "Decisions", "Runtime", "Architecture", "Disk"] as const;
/** Also a tab of a plugin: "plugin:<name>/<panel>". */
export type Tab = (typeof tabNames)[number] | `plugin:${string}`;

/** One tab. Its host element is made once and kept, so a view keeps its own state in it. */
export interface View {
  /** Draws the project. Runs on every change of the projects while the tab is shown, so it has to be cheap, keep what the owner is typing, and start slow scans only for a new project or on request. */
  show(p: Project, host: HTMLElement): void;
  /** The tab is left. */
  hide?(): void;
  /** The number beside the tab's name; 0 shows none. */
  badge?(p: Project): number;
}

/** What the tabs ask of the window. main.ts fills it in. */
export interface App {
  projects(): Project[];
  current(): Project | undefined;
  /** Shows a project, on a tab. */
  select(project: string, tab?: Tab): void;
  /** Draws the window again. */
  redraw(): void;
  /** Runs a Rust command that changes the projects, then loads them again. Undefined when it failed (the owner was told). */
  change<T>(command: string, args: Record<string, unknown>): Promise<T | undefined>;
  /** Opens a file of the project in the Code tab. `path` is relative to its folder, with forward slashes. */
  openFile(p: Project, path: string, line?: number): void;
  /** Opens a terminal in the project, to the right of the focused one if asked, and types a command line into it. */
  runInTerminal(p: Project, name: string, line: string, place?: "right"): Promise<void>;
  /** Starts Claude on a task. */
  send(p: Project, t: Task): unknown;
  showTerminal(id: string): unknown;
  hasTerminal(id: string): boolean;
}
export const app = {} as App;
