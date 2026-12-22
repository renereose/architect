// Runs the built app on scratch data and talks to it as Claude Code does: node scripts/check.mjs <path of the app>
import { spawn } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const exe = resolve(process.argv[2]);
const home = mkdtempSync(join(tmpdir(), "arc-"));
const project = join(home, "Demo");
mkdirSync(project);
writeFileSync(join(home, "projects.json"), JSON.stringify([{ id: "P", name: "Demo", path: project, tasks: [], decisions: [] }]));
const env = { ...process.env, ARCHITECT_HOME: home };

function ask(flag, input) {
  return new Promise((done, fail) => {
    const p = spawn(exe, [flag], { cwd: project, env });
    let out = "";
    p.stdout.on("data", (d) => (out += d));
    p.on("error", fail);
    p.on("close", () => done(out));
    p.stdin.end(input);
    setTimeout(() => (p.kill(), fail(new Error(`${flag} did not answer`))), 20000).unref();
  });
}
function expect(what, text, wanted) {
  if (!text.includes(wanted)) throw new Error(`${what}: wanted "${wanted}", got "${text}"`);
  console.log(`ok: ${what}`);
}

const call = (id, name, args) => JSON.stringify({ jsonrpc: "2.0", id, method: "tools/call", params: { name, arguments: args } }) + "\n";
expect("a tool call without the app", await ask("--mcp", call(1, "list_tasks", {})), "Architect is not running");
expect("a hook without the app is silent", `[${await ask("--hook", "{}")}]`, "[]");

const app = spawn(exe, [], { env, stdio: "inherit" });
try {
  for (let i = 0; !existsSync(join(home, "hooks.sock")); i++) {
    if (i > 120 || app.exitCode !== null) throw new Error("the app did not start");
    await new Promise((r) => setTimeout(r, 250));
  }
  const hello = JSON.stringify({ jsonrpc: "2.0", id: 0, method: "initialize", params: { clientInfo: { name: "check" } } }) + "\n";
  expect("a tool call", await ask("--mcp", hello + call(1, "add_task", { title: "Ünïcode \"quoted\"" })), "Filed as DEM-1");
  const payload = { hook_event_name: "SessionStart", cwd: project, session_id: "s" };
  expect("a starting session gets the board", await ask("--hook", JSON.stringify(payload)), "DEM-1 [inbox] Ünïcode \"quoted\"");
  expect("the task is saved", readFileSync(join(home, "projects.json"), "utf8"), "From check");
} finally {
  app.kill();
}
