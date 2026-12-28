// Runs a debug build of the app on scratch data and works with it as a paired Mac does, on a Mac:
//   node scripts/check-remote.mjs src-tauri/target/debug/architect ../link/target/debug/architect-link
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { connect } from "node:net";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { createInterface } from "node:readline";

const [app, link] = process.argv.slice(2).map((p) => resolve(p));
const scratch = () => mkdtempSync(join(tmpdir(), "arc-"));
const pc = scratch(), mac = scratch(), project = join(pc, "Demo");
mkdirSync(project);
writeFileSync(join(pc, "projects.json"), JSON.stringify([{ id: "P", name: "Demo", path: project, tasks: [], decisions: [] }]));
// The owner starts pairing in the window on the PC, and works in a terminal there.
writeFileSync(join(pc, "drive.js"), `(async () => {
  const say = (o) => invoke("drive_say", { text: JSON.stringify(o) }), invoke = window.__TAURI_INTERNALS__.invoke;
  await invoke("remote_pair");
  say(await invoke("remote_state"));
  const tab = [...document.querySelectorAll("button")].find((b) => b.innerText.trim().startsWith("Sessions"));
  tab.click(); // where the PC once took what a Mac had just opened
  let was = "";
  setInterval(async () => {
    if (!was.includes('"tasks":2') && (await invoke("projects"))[0].tasks.length === 2) document.querySelector(".t-taken button")?.click();
    const now = JSON.stringify({ paired: (await invoke("remote_state")).paired, taken: !!document.querySelector(".t-taken"), tasks: (await invoke("projects"))[0].tasks.length, shown: document.querySelectorAll(".t-view").length });
    if (now !== was) (was = now), invoke("drive_say", { text: now });
  }, 200);
})()`);
const env = { ...process.env, ARCHITECT_LINK_LOCAL: "1" };
const running = [];
function start(exe, args, more, stdin = "ignore") {
  const p = spawn(exe, args, { env: { ...env, ...more }, stdio: [stdin, "pipe", "inherit"] });
  const lines = [], waiting = [];
  createInterface({ input: p.stdout }).on("line", (l) => (lines.push(l), waiting.splice(0).forEach((w) => w())));
  running.push(p);
  let read = 0;
  /** The next line that fits. */
  p.until = async (fits, what) => {
    const end = Date.now() + 20000;
    for (;;) {
      while (read < lines.length) {
        const l = lines[read++];
        if (fits(l)) return l;
      }
      if (Date.now() > end) throw new Error(`no ${what}; it said ${lines.slice(-3)}`);
      await Promise.race([new Promise((r) => waiting.push(r)), new Promise((r) => setTimeout(r, 500))]);
    }
  };
  return p;
}
const ok = (what) => console.log(`ok: ${what}`);

/** A connection to the helper: asks, and gives the answer and the socket with what followed it. */
function ask(message) {
  return new Promise((done, fail) => {
    const s = connect(join(mac, "link.sock"));
    let got = Buffer.alloc(0);
    const hear = (d) => {
      got = Buffer.concat([got, d]);
      const at = got.indexOf(10);
      if (at < 0) return;
      s.off("data", hear);
      s.pause();
      if (at + 1 < got.length) s.unshift(got.subarray(at + 1));
      done([JSON.parse(got.subarray(0, at)), s]);
    };
    s.on("data", hear).on("error", fail).write(JSON.stringify(message) + "\n");
    s.setTimeout(20000, () => fail(new Error(`no answer to ${message.op}`)));
  });
}

/** A window on the Mac. */
async function open(id) {
  const [hello, s] = await ask({ op: "open", id, ask: { op: "ui" } });
  assert.deepEqual(hello, {});
  const w = { events: [], output: new Map(), s }, calls = new Map();
  let got = Buffer.alloc(0), n = 0;
  s.setTimeout(0);
  s.on("data", (d) => {
    got = Buffer.concat([got, d]);
    while (got.length >= 5 && got.length >= 5 + got.readUInt32BE(1)) {
      const body = got.subarray(5, 5 + got.readUInt32BE(1));
      if (got[0] === 1) {
        const c = body.readUInt32BE(0);
        if (!w.output.has(c)) w.output.set(c, []);
        w.output.get(c).push(body.subarray(8));
      } else {
        const m = JSON.parse(body);
        if (m.event) w.events.push(m);
        else if (calls.has(m.id)) calls.get(m.id)(m);
      }
      got = got.subarray(5 + body.length);
    }
  });
  s.resume(); // ask() has stopped it
  w.send = (cmd, args = {}) => {
    const body = Buffer.from(JSON.stringify({ id: ++n, cmd, args })), head = Buffer.alloc(4);
    head.writeUInt32BE(body.length);
    s.write(Buffer.concat([head, body]));
    const id = n;
    return new Promise((r) => calls.set(id, r));
  };
  w.call = async (cmd, args) => {
    const m = await w.send(cmd, args);
    if ("error" in m) throw new Error(m.error);
    return m.ok;
  };
  w.text = (c) => Buffer.concat(w.output.get(c) ?? []).toString();
  return w;
}
async function until(what, is) {
  for (const end = Date.now() + 15000; !(await is()); ) {
    if (Date.now() > end) throw new Error(`never: ${what}`);
    await new Promise((r) => setTimeout(r, 50));
  }
  ok(what);
}

try {
  const window = start(app, [], { ARCHITECT_HOME: pc, ARCHITECT_DRIVE: join(pc, "drive.js") });
  const helper = start(link, [mac], {}, "pipe");
  await helper.until((l) => l === "ready", "helper");
  const { offer } = JSON.parse(await window.until((l) => l.startsWith('{"error"') || l.includes('"offer"'), "number"));
  assert.match(offer.number, /^\d{6}$/);
  const paired = (await ask({ op: "pair", typed: offer.code, name: "Test Mac" }))[0];
  assert(paired.id, JSON.stringify(paired));
  await window.until((l) => l.includes('"Test Mac"'), "paired Mac in the PC's window");
  ok("pairs");

  const [page, rest] = await ask({ op: "open", id: paired.id, ask: { op: "asset", path: "/index.html" } });
  assert.deepEqual(page, {});
  let html = "";
  for await (const d of rest) html += d;
  assert(html.includes('<ul id="projects">'), html.slice(0, 200));
  assert((await ask({ op: "open", id: paired.id, ask: { op: "asset", path: "/../src-tauri/Cargo.toml" } }))[0].error);
  ok("serves the interface, and nothing outside it");

  const w = await open(paired.id);
  assert.equal((await w.call("projects"))[0].name, "Demo");
  await assert.rejects(w.call("rename_project", { id: "none", name: "x" }), /That project is gone/);
  for (const cmd of ["remote_pair", "browser_go", "plugin:window|close", "reveal", "drive_say"]) await assert.rejects(w.call(cmd), /only on the PC/);
  await assert.rejects(w.call("no_such_command"));
  assert.equal(await w.call("plugin:app|version"), "0.2.0".replace(/.*/, JSON.parse(readFileSync(new URL("../package.json", import.meta.url))).version));
  ok("runs commands, passes errors on, refuses what is the PC's");

  await w.call("add_task", { project: "P", fields: { title: "From the Mac" } });
  await window.until((l) => l.includes('"tasks":1'), "task in the PC's window");
  await until("tells of a change", () => w.events.some((e) => e.event === "changed"));

  // A terminal: opened from the Mac, known to the PC's window, bytes as they are.
  const id = await w.call("open_terminal", { project: "P", task: null, name: "T", cols: 80, rows: 24, output: "__CHANNEL__:4000000001" });
  for (const c of "echo one-$((1+1))\r") w.send("write_terminal", { id, data: c }); // in their order
  await until("types into a terminal, in order", () => w.text(4000000001).includes("one-2"));
  await window.until((l) => l.includes('"shown":1') && l.includes('"taken":true'), "terminal in the PC's window, which leaves it to the Mac");
  // A second window takes it; the first is told with no bytes, and gets it back when the second is gone.
  const w2 = await open(paired.id);
  await w2.call("attach_terminal", { id, cols: 90, rows: 20, output: "__CHANNEL__:4000000002" });
  await until("a second window takes the terminal", () => w2.text(4000000002).includes("one-2") && w.output.get(4000000001).at(-1).length === 0);
  // Much output while nobody draws it: the program waits, the app does not.
  await w2.call("drew_terminal", { output: 4000000002, bytes: 1 });
  w2.send("write_terminal", { id, data: "yes 0123456789 | head -c 6000000; echo end-$((2+2))\r" });
  await until("output waits when it is not drawn", () => w2.text(4000000002).length > 1e6);
  assert(!w2.text(4000000002).includes("end-4"));
  w2.s.destroy();
  await until("a window that is gone frees its terminals", () => w.events.some((e) => e.event === "terminals-free" && e.payload.includes(id)));
  await w.call("attach_terminal", { id, cols: 80, rows: 24, output: "__CHANNEL__:4000000003" });
  await until("and the program went on", () => Buffer.concat(w.output.get(4000000003)?.slice(-20) ?? []).includes("end-4"));
  // The owner clicks Show here on the PC, when there is a second task.
  await w.call("add_task", { project: "P", fields: { title: "Show here" } });
  await window.until((l) => l.includes('"tasks":2') && l.includes('"taken":false'), "terminal back on the PC");
  await until("the PC takes it back", () => w.output.get(4000000003).at(-1).length === 0);

  const server = createServer((_, r) => r.end("from the PC")).listen(0, "127.0.0.1");
  await new Promise((r) => server.once("listening", r));
  const { port } = server.address();
  assert.equal((await ask({ op: "forward", id: paired.id, port }))[0].taken, true); // the "Mac" is this computer
  const at = port > 40000 ? port - 10000 : port + 10000;
  const [there, hold] = await ask({ op: "forward", id: paired.id, port, at });
  assert.deepEqual(there, {});
  hold.setTimeout(0);
  assert.equal(await (await fetch(`http://127.0.0.1:${at}/`)).text(), "from the PC");
  hold.destroy();
  await until("a port of the PC is there, and gone again", () => fetch(`http://127.0.0.1:${at}/`).then(() => false, () => true));
  server.close();

  await w.call("close_terminal", { id });
  await until("the end of a terminal is told", () => w.events.some((e) => e.event === "terminal-ended" && e.payload === id));
  await w.call("stop_terminals");
  console.log("All good.");
} finally {
  for (const p of running) p.kill();
}
