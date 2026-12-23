# Architect for Windows

A separate app from the Mac one, made with [Tauri 2](https://tauri.app): Rust in `src-tauri`, TypeScript in `src`.
It shares the format of `projects.json`, the hook payloads and the MCP tools with the Mac app, not its code.

It has the Mac app's tabs: Overview, Tasks, Sessions, Code, Browser, Agent runs, Skills & agents, Decisions, Runtime,
Architecture and Disk, with settings, themes, a command palette, shortcuts and plugins.
Different from the Mac app: web pages and panels of plugins open in windows of their own, without the console panel; there are no settings per
project, no welcome wizard, and terminals are not reopened after a restart of the computer.

## How it fits together

- `src/app.ts` is what a tab is (`View`) and what it may ask of the window (`app`). `main.ts` fills it in and has the
  header, sidebar and keys. A tab's own files are named after it, in `src` and in `src-tauri/src`.
- `store.rs` keeps `projects.json`; `board.rs` has the rules of tasks and cycles. A project stays plain JSON, so fields
  only the Mac app knows are kept. `settings.rs` keeps `settings.json`, with the Mac app's keys (`settings-list.ts`).
- `daemon.rs`: `architect.exe --daemon` owns the terminals (ConPTY), so they go on when the app is quit. `terminals.rs`
  is the app's side of its socket, `terminals.ts` and `panes-layout.ts` the panes, drawn with xterm.js.
- `link.rs`: Claude Code starts `architect.exe --hook` and `architect.exe --mcp`, which pass one JSON message on to the
  running app over `hooks.sock` in the data folder. `agents.rs` answers it; `work.rs` follows what Claude does.
- `connect.rs` sets a project up for Claude Code, only after the owner agreed, and takes it out again.
- `plugins.rs` reads plugins ([docs/PLUGINS.md](../docs/PLUGINS.md)) and keeps what the owner allowed;
  `plugins/install.rs` downloads them, `plugins/panels.rs` shows their pages. A page of a plugin or of the browser is
  never framed in the main window, and `only_main` in `main.rs` refuses every command to any other window.
- Send to Dev passes only the task's id to Claude, which reads the task through `get_task`. Text written by agents
  never gets into a command line.
- `code.rs` and `git.rs`: paths from the window go through `system::inside`, which refuses what is outside the project.
- `storage.rs` removes only what its last scan listed, and checks it again first. Folders go to the Recycle Bin; what
  does not fit in it stays.
- Web pages never go into a frame of the main window: on Windows a frame could read what the app sends its own page.
  The browser window (`runtime.rs`) has a label no capability names, so its pages can't call the app.

- `remote.rs` lets paired Macs in ([docs/REMOTE.md](../docs/REMOTE.md)); the connection and the pairing are the crate
  `../link`, which the Mac app uses too. The Mac calls the same commands as this window; `far.rs` has those only it needs.
  In Architect 0.7 on the Mac this interface ran itself: `remote.ts` then stands in for Tauri.
  So a new command works from a Mac by itself, unless it shows something on the PC's screen: refuse it in `refused`
  and do it in `remote.ts` instead. An event a Mac should hear goes in `EVENTS`.

## Build

Needs Node.js 22.12 or newer and Rust 1.93 or newer; on Windows also the Visual Studio C++ build tools.

```
npm ci
npm run tauri dev      # run it; also works on a Mac, for development
npm run tauri build    # on Windows: the installer, in src-tauri/target/release/bundle/nsis
```

`access.rs` holds a paired Mac that may use only some folders to them. A command it does not list is refused, so a new one is
closed to such a Mac until it is added there.

Tests: `npm test`, `cargo test` in `src-tauri` (after `npm run build`, whose output the app embeds), and
`node scripts/check.mjs <path of the built app>`, which runs the app on scratch data and talks to it as Claude Code does.
To check the window by script, give a debug build (`npx tauri build --debug --no-bundle`) a file of JavaScript in
`ARCHITECT_DRIVE`; it prints what the script passes to the command `drive_say`, and "quit" ends the app.
`node scripts/check-remote.mjs <debug build> ../link/target/debug/architect-link` works with it as a paired Mac does (on a Mac).
The ignored test connects the real Claude Code and changes its settings, so leave that one to CI.

`node scripts/pictures.mjs <built app> <folder>` moves and resizes the window with a real mouse and photographs the app with
a demo project. It takes over the mouse and only works on Windows; CI runs it.

CI builds the installer on every pull request and push to `main`: open the run and download `architect-windows`.
The installer is not signed, so Windows SmartScreen warns before it runs.

## Data

`%APPDATA%\Architect\projects.json`. Set `ARCHITECT_HOME` to a scratch folder to test without touching it.
On a Mac it uses its own folder, never the Mac app's data.
