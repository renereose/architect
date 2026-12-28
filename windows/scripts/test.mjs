// The pure parts of the window: node --experimental-strip-types scripts/test.mjs
import assert from "node:assert/strict";

const { allowed, commandFor, keysOf, parseShortcut, pressed, shown, addCommands, commands } = await import("../src/commands.ts");
const { fit, fuzzy, newer, ordered, update } = await import("../src/pure.ts");
const { check, settingsList, tabIds } = await import("../src/settings-list.ts");
const { builtIn, color, readTheme, slots } = await import("../src/palettes.ts");

// Shortcuts
assert.equal(parseShortcut("Shift+CMD+P"), "ctrl+shift+p");
for (const bad of ["p", "shift+p", "ctrl+ctrl+p", "ctrl+", "ctrl+nope", "hyper+p", ""]) assert.equal(parseShortcut(bad), null, bad);
assert.equal(parseShortcut("f5"), "f5");
assert.equal(parseShortcut("c", true), "c");
const press = (key, code, mods = {}) => ({ key, code, ctrlKey: false, shiftKey: false, altKey: false, metaKey: false, ...mods });
assert.equal(pressed(press("!", "Digit1", { ctrlKey: true, shiftKey: true })), "ctrl+shift+1");
assert.equal(pressed(press("P", "KeyP", { ctrlKey: true, shiftKey: true })), "ctrl+shift+p");
assert.equal(pressed(press("з", "KeyP", { ctrlKey: true })), "ctrl+p");
assert.equal(pressed(press("Control", "ControlLeft", { ctrlKey: true })), null);
assert.equal(pressed(press("@", "Digit2", { ctrlKey: true, altKey: true, getModifierState: () => true })), null);
assert.equal(shown("ctrl+shift+p"), "Ctrl+Shift+P");

// Where the keyboard is
for (const k of ["ctrl+1", "ctrl+shift+p", "ctrl+,", "ctrl+shift+t"]) assert(allowed(k, "terminal"), k);
for (const k of ["ctrl+b", "ctrl+p", "alt+z", "f5", "c"]) assert(!allowed(k, "terminal"), k);
for (const k of ["c", "shift+c", "ctrl+a", "ctrl+left"]) assert(!allowed(k, "input"), k);
for (const k of ["ctrl+s", "ctrl+b", "alt+z", "f7"]) assert(allowed(k, "editor"), k);
// The same interface on a Mac: Cmd is the shortcut key, also in a terminal, and Ctrl stays with the program in it.
assert.equal(pressed(press("t", "KeyT", { metaKey: true }), true), "ctrl+t");
assert.equal(pressed(press("c", "KeyC", { ctrlKey: true }), true), null);
assert(allowed("ctrl+t", "terminal", true) && !allowed("c", "terminal", true));

// What a terminal prints comes as a buffer or as a list of numbers; only nothing at all means another window has it.
{
  let hear, index = 0, taken = 0;
  const drawn = [], told = [];
  globalThis.window = { __TAURI_INTERNALS__: { transformCallback: (f) => ((hear = f), 1), invoke: async (cmd, args) => told.push([cmd, args.bytes]) } };
  const { drawOn } = await import("../src/output.ts");
  drawOn({ write: (bytes, done) => (drawn.push(...bytes.slice(0, 2)), done()) }, () => taken++);
  const say = (message) => hear({ message, index: index++ });
  say(new Uint8Array([1, 2]).buffer);
  say([3, 4]);
  say(Array(65536).fill(5));
  assert.deepEqual([drawn, taken, told], [[1, 2, 3, 4, 5, 5], 0, [["drew_terminal", 65540]]]);
  say(new ArrayBuffer(0));
  assert.equal(taken, 1);
  delete globalThis.window;
}

const { frames } = await import("../src/remote.ts");
{
  const got = [];
  const take = frames((kind, data) => got.push([kind, ...data]));
  const bytes = [0, 0, 0, 0, 2, 7, 8, 1, 0, 0, 0, 0, 1, 0, 0, 0, 1, 9];
  for (const b of bytes) take(new Uint8Array([b]));
  take(new Uint8Array(bytes));
  take(new Uint8Array([...bytes, ...bytes.slice(0, 6)]));
  take(new Uint8Array(bytes.slice(6)));
  assert.deepEqual(got, Array(4).fill([[0, 7, 8], [1], [1, 9]]).flat());
}
assert(!allowed("space", "button") && allowed("c", "button"));

// Commands and the owner's keys
addCommands({ id: "a", title: "A", keys: "ctrl+s", when: () => false, run() {} }, { id: "b", title: "B", keys: "ctrl+s", run() {} });
addCommands({ id: "b", title: "B2", keys: "ctrl+s", run() {} });
assert.equal(commands.length, 2);
assert.equal(commandFor("ctrl+s", {}).title, "B2");
assert.equal(commandFor("ctrl+s", { b: "" }), undefined);
assert.equal(keysOf(commands[1], { b: "x" }), null);
assert.equal(keysOf({ id: "tasks.new" }, { "tasks.new": "x" }), "x");

// Tabs
const ids = ["a", "b", "c", "d"];
const widths = () => ({ icon: 30, named: 100 });
assert.deepEqual(ordered(ids, ["c", "gone", "a"]), ["c", "a", "b", "d"]);
assert.deepEqual([...fit(ids, "a", 400, "always", 20, widths).labeled], ids);
assert.deepEqual([...fit(ids, "b", 200, "always", 20, widths).labeled], ["b"]);
assert.deepEqual(fit(ids, "d", 160, "always", 20, widths), { shown: ["a", "d"], labeled: new Set(["d"]), overflow: ["b", "c"] });
assert.equal(fit(ids, "a", 0, "never", 20, widths).labeled.size, 0);

// Updates
assert(newer("0.10.0", "0.9.9") && !newer("0.1.0", "0.1.0") && newer("1.0.1", "1.0"));
const release = (tag_name, more = {}) => ({ tag_name, html_url: `u/${tag_name}`, draft: false, prerelease: false, ...more });
const releases = [release("v9.0.0"), release("windows-v0.3.0", { draft: true }), release("windows-v0.4.0", { prerelease: true }), release("windows-v0.2.0"), release("windows-v0.10.0")];
assert.deepEqual(update(releases, "0.1.0"), { version: "0.10.0", url: "u/windows-v0.10.0" });
assert.equal(update(releases, "0.10.0"), undefined);

// Search
assert(fuzzy("ntk", "New Task") !== null && fuzzy("xyz", "New Task") === null);
assert(fuzzy("task", "New Task") > fuzzy("task", "Toggle a sidebar kind"));

// Settings
const s = (key) => settingsList.find((x) => x.key === key);
for (const x of settingsList) assert.equal(check(x, x.fallback), null, x.key);
assert.equal(new Set(settingsList.map((x) => x.key)).size, settingsList.length);
assert(check(s("terminal.fontSize"), 5) && check(s("editor.tabSize"), 2.5) && check(s("editor.autosave"), "no"));
assert(check(s("terminal.env"), { A: 1 }) && check(s("terminal.env"), null) && check(s("editor.hiddenFolders"), [1]));
assert.equal(s("general.startupTab").options.length, tabIds.length + 1);

// Themes
for (const p of builtIn) assert.equal(Object.keys(p.colors).length, slots.length, p.id);
const ghost = readTheme("# x\nbackground = 101010\nforeground = #eee\npalette = 1=#ff0000\n", "G");
assert(ghost.dark && ghost.colors.error === "#ff0000" && ghost.colors.text === "#eeeeee");
assert.equal(readTheme(JSON.stringify(builtIn[2]), "x").name, "Monokai Pro");
const dict = (name, v) => `<key>${name}</key><dict><key>Red Component</key><real>${v}</real><key>Green Component</key><real>${v}</real><key>Blue Component</key><real>${v}</real></dict>`;
assert.equal(color({ ...readTheme(`<?xml?><plist>${dict("Background Color", 1)}${dict("Foreground Color", 0)}</plist>`, "i"), id: "i" }, "bg"), "#ffffff");
assert.throws(() => readTheme("hello", "h"));
assert.throws(() => readTheme('{"id":"x","name":"y","dark":true,"colors":{"bg":"url(x)"}}', "h"));

// Plugins' languages: the sample's, and what else a Monarch tokenizer may hold
const { tokenizer } = await import("../src/plugins-editor.ts");
const { readFileSync } = await import("node:fs");
const read = (monarch, line, t = tokenizer(monarch), state = t.startState()) => {
  const stream = { string: line, pos: 0, next() { return this.string[this.pos++]; } }, out = [];
  for (let from = 0; stream.pos < line.length; from = stream.pos) {
    const name = t.token(stream, state);
    assert(stream.pos > from, "it always moves on");
    if (name) out.push([line.slice(from, stream.pos), name]);
  }
  return out;
};
const dotenv = JSON.parse(readFileSync(new URL("../../plugins/example-plugin/languages/dotenv.json", import.meta.url), "utf8")).monarch;
assert.deepEqual(read(dotenv, "export A=1 # x"), [["export", "keyword"], ["A", "attributeName"], ["1", "number"], [" # x", "comment"]]);
const other = {
  words: ["if"], id: "[a-z]+",
  tokenizer: {
    root: [{ include: "@space" }, ["@id", { cases: { "@words": "keyword", "@default": "type" } }], ['"', { token: "string", next: "@text" }], ["(?=!)", { token: "", next: "@bang" }]],
    space: [["\\s+", ""], { include: "root" }], text: [['"', "string", "@pop"], ['[^"]+', "string"]], bang: [["!", "number", "@pop"]],
  },
};
assert.deepEqual(read(other, 'if b "c d" !'), [["if", "keyword"], ["b", "typeName"], ['"', "string"], ["c d", "string"], ['"', "string"], ["!", "number"]]);
assert.deepEqual(read({ tokenizer: { root: [["", "x", "root"]] } }, "ab"), []);

// A command called without an argument it needs fails only when it runs, often in silence: compare the calls with src-tauri.
const { readdirSync } = await import("node:fs");
const sources = (dir, end) => readdirSync(new URL(dir, import.meta.url), { recursive: true }).filter((f) => f.endsWith(end)).map((f) => [f, readFileSync(new URL(dir + f.replaceAll("\\", "/"), import.meta.url), "utf8")]);
const needs = new Map();
for (const [, text] of sources("../src-tauri/src/", ".rs")) {
  for (const [, name, args] of text.matchAll(/#\[tauri::command[^\]]*\]\s*(?:pub )?(?:async )?fn (\w+)(?:<[^>]*>)?\(([^{]*?)\)\s*(?:->|\{)/g)) {
    needs.set(name, [...args.matchAll(/(\w+): (?!(?:tauri::)?(?:State|AppHandle|Webview|Window|Option)\b)[&\w]/g)].map((m) => m[1].replace(/^_+/, "").replace(/_(\w)/g, (_, c) => c.toUpperCase())));
  }
}
let calls = 0;
for (const [file, text] of sources("../src/", ".ts")) {
  for (const [, name, given = ""] of text.matchAll(/(?:invoke|run)(?:<[^(]*>)?\("(\w+)"(?:,\s*(\{[^;]*?\}))?\)/g)) {
    calls++;
    if (given.includes("...")) continue;
    assert.deepEqual((needs.get(name) ?? []).filter((n) => !new RegExp(`\\b${n}\\b`).test(given)), [], `${file} calls ${name} without`);
  }
}
assert(needs.size > 80 && calls > 80, `found ${needs.size} commands and ${calls} calls`);

console.log("All window tests pass.");
