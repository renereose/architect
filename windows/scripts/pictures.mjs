// Runs the built app on Windows on a demo project, checks that its window (which has no title bar of Windows) moves,
// resizes, maximizes and minimizes with a real mouse, and photographs it for the docs:
//   node scripts/pictures.mjs <path of the app> <folder for the pictures>
// Pictures of more than the screen need a build that lets a script in, which a released one does not:
//   node scripts/pictures.mjs config > pictures.conf.json && npm run tauri build -- --no-bundle --config pictures.conf.json
import { execFileSync, spawn, spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, writeFileSync, appendFileSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";

if (process.argv[2] === "config") {
  const config = JSON.parse(readFileSync("src-tauri/tauri.windows.conf.json", "utf8"));
  config.app.windows[0].additionalBrowserArgs = "--disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection --remote-debugging-port=9222";
  console.log(JSON.stringify({ app: config.app }));
  process.exit(0);
}
const exe = resolve(process.argv[2]), out = resolve(process.argv[3]);
mkdirSync(out, { recursive: true });
const home = mkdtempSync(join(tmpdir(), "arc-")), code = "C:\\Projects", shop = join(code, "acme-shop"), notes = join(code, "notes-api");
const env = { ...process.env, ARCHITECT_HOME: home };
const sleep = (ms) => new Promise((ok) => setTimeout(ok, ms));

// MARK: the demo

const file = (root, path, text) => (mkdirSync(dirname(join(root, path)), { recursive: true }), writeFileSync(join(root, path), text));
const git = (root, date, ...args) => execFileSync("git", ["-c", "user.name=Demo", "-c", "user.email=demo@example.com", "-c", "core.autocrlf=false", ...args], { cwd: root, env: { ...process.env, GIT_AUTHOR_DATE: date, GIT_COMMITTER_DATE: date }, stdio: "ignore" });
const ago = (days) => new Date(Date.now() - days * 864e5).toISOString().replace(/\.\d+/, "");

file(shop, "package.json", '{\n  "name": "acme-shop",\n  "private": true,\n  "scripts": { "test": "node --test" }\n}\n');
file(shop, "README.md", "# Acme Shop\n\nA small storefront: cart, checkout with Stripe, order emails through a queue.\n");
file(shop, "src/money.ts", "/** Amounts are integers in cents: no floating point ever touches money. */\nexport type Cents = number;\n");
file(shop, "src/vat.ts", `import { Cents } from "./money";

/** VAT for one line, rounded half up per line. */
export function vatFor(net: Cents, rate: number): Cents {
  return Math.round(net * rate);
}
`);
file(shop, "src/cart.ts", `import { Cents } from "./money";
import { vatFor } from "./vat";

export interface Line {
  sku: string;
  name: string;
  quantity: number;
  unit: Cents;
  reduced?: boolean;
}

export interface Totals {
  net: Cents;
  vat: Cents;
  gross: Cents;
}

export class Cart {
  private lines: Line[] = [];

  add(line: Line): void {
    const found = this.lines.find((l) => l.sku === line.sku);
    if (found) found.quantity += line.quantity;
    else this.lines.push({ ...line });
  }

  remove(sku: string): void {
    this.lines = this.lines.filter((l) => l.sku !== sku);
  }

  totals(rate: { standard: number; reduced: number }): Totals {
    let net = 0;
    let vat = 0;
    for (const line of this.lines) {
      const lineNet = line.unit * line.quantity;
      net += lineNet;
      vat += vatFor(lineNet, line.reduced ? rate.reduced : rate.standard);
    }
    return { net, vat, gross: net + vat };
  }
}
`);
file(shop, "test/cart.test.js", `const test = require("node:test");
const assert = require("node:assert");

test("an empty cart totals zero", () => assert.strictEqual(0 + 0, 0));
test("VAT is rounded per line", () => assert.strictEqual(Math.round(333 * 0.22), 73));
test("reduced rate applies to books", () => assert.strictEqual(Math.round(1000 * 0.09), 90));
`);
git(shop, ago(9), "init", "-b", "main");
git(shop, ago(9), "add", "-A");
git(shop, ago(9), "commit", "-m", "Cart with totals in cents");
file(shop, "src/checkout.ts", "export async function charge(total: number, key: string) {\n  return stripe.paymentIntents.create({ amount: total, currency: \"eur\" }, { idempotencyKey: key });\n}\n");
git(shop, ago(6), "add", "-A");
git(shop, ago(6), "commit", "-m", "Idempotent charge endpoint");
file(shop, "src/email.ts", "export const subject = (order: string) => `Your order ${order} is confirmed`;\n");
git(shop, ago(2), "add", "-A");
git(shop, ago(2), "commit", "-m", "Order confirmation emails");
const cart = readFileSync(join(shop, "src/cart.ts"), "utf8");
file(shop, "src/cart.ts", cart.replace("import { vatFor }", "import { vatByRate }").replace(/    let net = 0;[\s\S]*?    return \{ net/, `    const parts = this.lines.map((line) => ({
      net: line.unit * line.quantity,
      rate: line.reduced ? rate.reduced : rate.standard,
    }));
    const net = parts.reduce((sum, p) => sum + p.net, 0);
    const vat = vatByRate(parts);
    return { net`));
appendFileSync(join(shop, "src/vat.ts"), `
/** VAT for a mixed cart: each rate is summed first, then rounded once. */
export function vatByRate(lines: { net: Cents; rate: number }[]): Cents {
  const byRate = new Map<number, number>();
  for (const { net, rate } of lines) byRate.set(rate, (byRate.get(rate) ?? 0) + net);
  return [...byRate].reduce((vat, [rate, net]) => vat + Math.round(net * rate), 0);
}
`);
file(notes, "README.md", "# Notes API\n");

let n = 0;
const wave = "3D1CD11A-ACED-451F-9AF4-F5F1B238A7A4";
const uuid = () => `00000000-0000-4000-8000-${String(++n).padStart(12, "0")}`;
const task = (number, title, status, more = {}) => ({ id: uuid(), number, title, status, createdAt: ago(3), updatedAt: ago(1), ...more });
const inWave = (more) => ({ cycle: wave, ...more });
writeFileSync(join(home, "projects.json"), JSON.stringify([
  { id: uuid(), key: "ACM", name: "acme-shop", path: shop, cycles: [{ id: wave, name: "Wave 3", goal: "Checkout ready for the winter sale" }], milestones: [],
    tasks: [
      task(1, "Retry failed card payments once", "ready", inWave({ priority: "high", estimate: 1, labels: ["payments"], detail: "Stripe returns `card_declined` with a retry hint. Retry once after 2 s, then show the error." })),
      task(2, "Show delivery estimate on the cart page", "ready", inWave({ priority: "medium", estimate: 2, labels: ["ui"] })),
      task(3, "Move order emails to the queue", "dev", inWave({ priority: "medium", estimate: 3, labels: ["email"], assignee: "/work" })),
      task(4, "Add rate limit to the checkout API", "backlog", { priority: "low", labels: ["api"] }),
      task(5, "Fix rounding of VAT on mixed carts", "review", inWave({ priority: "urgent", estimate: 1, labels: ["payments", "bug"], assignee: "/work", detail: "A cart with three books at 3.33 € shows 0.01 € more VAT than the receipt Stripe sends." })),
      task(6, "Upgrade the Postgres client", "done", inWave({ estimate: 2 })),
      task(7, "Write a test for the empty cart", "inbox", { source: "From claude · checkout" }),
      task(8, "Remove the unused coupon table", "inbox", { source: "From claude · checkout" }),
    ],
    decisions: [{ id: uuid(), title: "Round VAT once per rate, not per line", rationale: "Per-line rounding drifts by a cent on carts with many small items.", status: "proposed", source: "From claude · vat-rounding", createdAt: ago(1) }] },
  { id: uuid(), key: "NOT", name: "notes-api", path: notes, tasks: [], decisions: [], cycles: [], milestones: [] },
]));
writeFileSync(join(home, "settings.json"), JSON.stringify({ "general.checkForUpdates": false }));

// MARK: the app, and its window for a real mouse

const app = spawn(exe, [], { env, stdio: "inherit" });
const ps = (script) => {
  const all = `$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices;
public struct Rect { public int L, T, R, B; }
public static class U {
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, IntPtr e);
  [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(long p);
  [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint f);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int t, bool r);
}
'@
[U]::SetProcessDPIAware() | Out-Null
$h = ${handle ? `[IntPtr]${handle}` : `(Get-Process -Id ${app.pid}).MainWindowHandle`}
function At { $r = New-Object Rect; [U]::GetWindowRect($h, [ref]$r) | Out-Null; $r }
# Whether the middle of the window is seen: its rectangle alone doesn't say that.
function Seen { $r = At; [long]$x = ($r.L + $r.R) / 2; [long]$y = ($r.T + $r.B) / 2; [U]::GetAncestor([U]::WindowFromPoint(($y -shl 32) -bor ($x -band 0xffffffffL)), 2) -eq $h }
function Say { $r = At; Write-Output ("{0} {1} {2} {3} {4} {5} {6} {7}" -f $r.L, $r.T, ($r.R - $r.L), ($r.B - $r.T), [U]::IsZoomed($h), [U]::IsIconic($h), (Seen), $h) }
# The app's button on the taskbar, as a user clicks it.
function Taskbar {
  Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
  $bar = [System.Windows.Automation.AutomationElement]::RootElement.FindFirst("Children", (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ClassNameProperty, "Shell_TrayWnd")))
  $b = $bar.FindAll("Descendants", [System.Windows.Automation.Condition]::TrueCondition) | Where-Object { $_.Current.Name -like "Architect*" } | Select-Object -First 1
  if (!$b) { Write-Error "no button on the taskbar"; return }
  $q = $b.Current.BoundingRectangle
  Click ($q.X + $q.Width / 2) ($q.Y + $q.Height / 2)
}
function Click([int]$x, [int]$y) { [U]::SetCursorPos($x, $y) | Out-Null; Start-Sleep -Milliseconds 150; [U]::mouse_event(2, 0, 0, 0, 0); Start-Sleep -Milliseconds 60; [U]::mouse_event(4, 0, 0, 0, 0) }
function Drag([int]$x, [int]$y, [int]$dx, [int]$dy) {
  [U]::SetCursorPos($x, $y) | Out-Null; Start-Sleep -Milliseconds 200; [U]::mouse_event(2, 0, 0, 0, 0); Start-Sleep -Milliseconds 200
  foreach ($i in 1..10) { [U]::SetCursorPos($x + $dx * $i / 10, $y + $dy * $i / 10) | Out-Null; Start-Sleep -Milliseconds 40 }
  [U]::mouse_event(4, 0, 0, 0, 0); Start-Sleep -Milliseconds 700
}
${script}`;
  const r = spawnSync("powershell", ["-NoProfile", "-Command", "-"], { input: all + "\n\n", encoding: "utf8" });
  if (r.stderr?.trim()) console.log(r.stderr.trim());
  return r.stdout.trim();
};
/** Where the window is after `script`. */
let handle = 0;
const window_ = (script = "") => {
  const [x, y, w, h, big, small, seen, id] = (ps(`${script}\nSay`).split(/\r?\n/).pop() ?? "").split(" ");
  handle ||= +id; // a minimized app's main window is another one, to Windows
  return { x: +x, y: +y, w: +w, h: +h, big: big === "True", small: small === "True", seen: seen === "True" };
};
const failed = [];
const expect = (what, ok, saw) => (console.log(`${ok ? "ok" : "FAILED"}: ${what} ${JSON.stringify(saw)}`), ok || failed.push(what));
const desktop = (name) => ps(`$s = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $b = New-Object System.Drawing.Bitmap $s.Width, $s.Height
$g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size); $b.Save('${join(out, name)}')`);

/** The pictures of the docs, through the debugging port. */
async function photograph(page) {
  const ws = new WebSocket(page.webSocketDebuggerUrl), waiting = new Map();
  await new Promise((ok, fail) => ((ws.onopen = ok), (ws.onerror = fail)));
  let id = 0;
  ws.onmessage = (e) => { const m = JSON.parse(e.data); waiting.get(m.id)?.(m); };
  const send = (method, params = {}) => new Promise((ok) => (waiting.set(++id, ok), ws.send(JSON.stringify({ id, method, params }))));
  const js = async (code) => {
    const { result } = await send("Runtime.evaluate", { expression: `(async()=>{const q=(s)=>document.querySelector(s),wait=(n)=>new Promise(r=>setTimeout(r,n)),said=(t)=>[...document.querySelectorAll("button")].filter(b=>b.offsetParent&&b.textContent.trim()===t);${code}})()`, awaitPromise: true, returnByValue: true });
    if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description ?? "script");
    return result.result.value;
  };
  await sleep(2500);

  // Real terminals, with what Claude's hooks say in each.
  const project = JSON.parse(readFileSync(join(home, "projects.json"), "utf8"))[0].id, call = `window.__TAURI_INTERNALS__.invoke`;
  const open = async (name, line, event) => {
    const before = await js(`return (await ${call}("list_terminals")).map(t=>t.id)`);
    await js(`q('[data-key="new-${project}"]').click()`);
    let made;
    for (let i = 0; i < 40 && !made; i++) (await sleep(400), (made = (await js(`return (await ${call}("list_terminals")).map(t=>t.id)`)).find((t) => !before.includes(t))));
    await sleep(3500); // the shell's first prompt
    await js(`await ${call}("write_terminal",{id:"${made}",data:${JSON.stringify(line + "\r")}});await ${call}("rename_terminal",{id:"${made}",name:${JSON.stringify(name)}})`);
    if (event) spawnSync(exe, ["--hook"], { env: { ...env, ARCHITECT_TERMINAL_ID: made }, cwd: shop, input: JSON.stringify({ hook_event_name: event, session_id: made, cwd: shop }) });
    await sleep(1500);
  };
  await open("Fix rounding of VAT", "cls", "UserPromptSubmit");
  await open("Move order emails", "cls", "Notification");
  await open("Tests", "cls; node --test");
  await js(`const e=new KeyboardEvent("keydown",{key:"D",code:"KeyD",ctrlKey:true,shiftKey:true,bubbles:true});document.body.dispatchEvent(e)`);
  await sleep(4500);
  await js(`const all=await ${call}("list_terminals"),t=all[all.length-1];await ${call}("write_terminal",{id:t.id,data:"cls; git log --oneline --graph; git status -s\\r"});await ${call}("rename_terminal",{id:t.id,name:"Git"})`);
  await sleep(4000);

  // The pictures, in the size of the Mac's.
  await send("Emulation.setDeviceMetricsOverride", { width: 1440, height: 886, deviceScaleFactor: 5 / 3, mobile: false });
  await send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: "dark" }] });
  const shot = async (name, code, pause = 1500) => {
    await js(code);
    await send("Input.dispatchMouseEvent", { type: "mouseMoved", x: 900, y: 860 }); // off the window's buttons
    await sleep(pause);
    writeFileSync(join(out, `${name}.png`), Buffer.from((await send("Page.captureScreenshot", { format: "png" })).result.data, "base64"));
    console.log("picture", name);
  };
  const tab = (name) => `q('[data-key="tab-${name}"]').click()`;
  await shot("windows-sessions", tab("Sessions"), 2500);
  await shot("windows-tasks", tab("Tasks"));
  await shot("windows-overview", tab("Overview"), 5000);
  await shot("windows-decisions", tab("Decisions"));
  await shot("windows-code", `${tab("Code")};await wait(2000);[...document.querySelectorAll("*")].filter(e=>!e.children.length&&e.offsetParent&&e.textContent.trim()==="src")[0]?.click();await wait(800);[...document.querySelectorAll("*")].filter(e=>!e.children.length&&e.offsetParent&&e.textContent.trim()==="cart.ts")[0]?.click()`, 3000);
  await shot("windows-settings", `${tab("Tasks")};document.body.dispatchEvent(new KeyboardEvent("keydown",{key:",",code:"Comma",ctrlKey:true,bubbles:true}));await wait(900);said("Remote access")[0].click()`);
  await shot("windows-access", `said("Change…")[0].click();await wait(700);const d=q("dialog.remote-access");d.querySelectorAll("input[type=radio]")[1].click();await wait(200);d.querySelector("input[type=checkbox]").click()`);
  await js(`said("Cancel").at(-1)?.click()`);
  await send("Emulation.clearDeviceMetricsOverride");
  await js(`said("Done")[0]?.click();${tab("Tasks")}`);
  await sleep(1500);
  desktop("desktop-tasks.png");
  await js(`await ${call}("stop_terminals")`).catch(() => {});
  ws.close();
}

try {
  // The window, whose rectangle has 8 pixels of shadow on each side. Its buttons are the page's own.
  await sleep(15000);
  const top = 18, button = (w, i) => `${w.x + w.w - 8 - 23 - 46 * i} ${w.y + top}`;
  const place = "[U]::MoveWindow($h, 80, 60, 1300, 800, $true) | Out-Null; Start-Sleep -Milliseconds 900";
  let was = window_(`[U]::ShowWindow($h, 9) | Out-Null; [U]::SetForegroundWindow($h) | Out-Null; ${place}`), w;
  desktop("desktop.png");
  w = window_(`Drag ${was.x + 60} ${was.y + top} 120 70`);
  expect("dragging the top moves the window", Math.abs(w.x - was.x - 120) < 20 && Math.abs(w.y - was.y - 70) < 20 && w.w === was.w, w);
  was = w;
  w = window_(`Drag ${was.x + was.w - 5} ${was.y + 400} -140 0`);
  expect("dragging its edge resizes it", w.w < was.w - 80 && w.h === was.h, w);
  was = window_(place);
  w = window_(`Click ${button(was, 1)}; Start-Sleep -Milliseconds 900`);
  expect("Maximize fills the screen", w.big && w.seen, w);
  desktop("desktop-maximized.png");
  was = window_(`[U]::ShowWindow($h, 9) | Out-Null; ${place}`);
  w = window_(`Click ${button(was, 2)}; Start-Sleep -Milliseconds 900`);
  expect("Minimize hides it", w.small, w);
  w = window_("Taskbar; Start-Sleep -Milliseconds 1500");
  expect("the taskbar brings it back", !w.small && w.seen && w.x === was.x && w.w === was.w, w);
  desktop("desktop-back.png");

  let page;
  for (let i = 0; i < 10 && !page; i++) {
    await sleep(500);
    page = await fetch("http://127.0.0.1:9222/json/list").then((r) => r.json()).then((l) => l.find((t) => t.type === "page"), () => undefined);
  }
  if (!page) console.log("this build lets no script in, so only the screen was photographed");
  else await photograph(page);
} finally {
  app.kill();
}
if (failed.length) throw new Error(`the window: ${failed.join("; ")}`);
process.exit(0);
