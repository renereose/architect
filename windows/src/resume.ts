/** Going back to Claude Code sessions, as the Mac app's Resume.swift: a new terminal runs `claude --resume <id>`. */
import { invoke } from "@tauri-apps/api/core";
import { app } from "./app";
import type { Project } from "./model";
import { button, element } from "./ui";

/** The session Claude last ran in a terminal, remembered so it can be resumed when the terminal is gone. */
interface Ran {
  terminal: string;
  session: string;
  project: string;
  name: string;
}
const KEY = "claude-sessions";
const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function ran(): Ran[] {
  try {
    const list = JSON.parse(localStorage.getItem(KEY) ?? "[]");
    return Array.isArray(list) ? list : [];
  } catch {
    return [];
  }
}
const save = (list: Ran[]) => localStorage.setItem(KEY, JSON.stringify(list.slice(-30)));

export const forget = (terminal: string) => save(ran().filter((r) => r.terminal !== terminal));

export function remember(r: Ran) {
  if (!uuid.test(r.session)) return;
  save([...ran().filter((o) => o.terminal !== r.terminal && o.session !== r.session), r]);
}

async function resume(p: Project, session: string, name: string) {
  if (!uuid.test(session)) return;
  save(ran().filter((r) => r.session !== session));
  await app.runInTerminal(p, name.slice(0, 60), `claude --resume ${session}`);
}

function row(p: Project, session: string, name: string, detail: string, done: () => void) {
  const b = button("", () => (done(), resume(p, session, name)), "t-session");
  b.append(element("span", name), element("small", detail), element("strong", "Resume"));
  b.title = `claude --resume ${session}`;
  return b;
}

/** The sessions to resume: those whose terminal is gone, then the project's earlier ones from Claude's transcripts. */
export function resumeList(p: Project, alive: (terminal: string) => boolean, done: () => void = () => {}) {
  const box = element("div", "", "t-resume");
  const gone = ran().filter((r) => r.project === p.id && !alive(r.terminal)).reverse().slice(0, 8);
  if (gone.length) {
    box.append(element("h3", "Claude sessions to resume"), ...gone.map((r) => row(p, r.session, r.name, "its terminal ended", done)));
  }
  const status = element("p", "Loading…", "fact");
  box.append(element("h3", "Earlier Claude sessions"), status);
  invoke<{ id: string; title: string; date: string }[]>("claude_sessions", { id: p.id }).then(
    (list) => {
      const others = list.filter((s) => !gone.some((r) => r.session === s.id));
      status.textContent = others.length ? "" : "No earlier sessions.";
      status.hidden = !!others.length;
      const when = (date: string) => new Date(date).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });
      box.append(...others.map((s) => row(p, s.id, s.title, when(s.date), done)));
    },
    (error) => (status.textContent = String(error)),
  );
  return box;
}
