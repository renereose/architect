# Architect for Windows

A separate app from the Mac one, made with [Tauri 2](https://tauri.app): Rust in `src-tauri`, TypeScript in `src`.
It shares the format of `projects.json`, the hook payloads and the MCP tools with the Mac app, not its code.

It has projects, the task board, decisions, terminals, and Claude Code: hooks, the MCP server and Send to Dev.
Not in it yet, compared with the Mac app: terminals that survive quitting, split panes, saved views and filters, editing
and ending cycles, worktrees, resuming sessions, work status, settings, themes, and the Code, Browser, Runs, Runtime,
Storage, Architecture and Skills tabs.

## How it fits together

- `src-tauri/src/store.rs` keeps `projects.json`; `board.rs` has the rules of tasks. A project stays plain JSON, so
  fields only the Mac app knows are kept.
- `terminals.rs` runs PowerShell on ConPTY (portable-pty); `src/terminals.ts` draws it with xterm.js.
- `link.rs`: Claude Code starts `architect.exe --hook` and `architect.exe --mcp`, which pass one JSON message on to the
  running app over `hooks.sock` in the data folder. `agents.rs` answers it.
- `connect.rs` sets a project up for Claude Code, only after the owner agreed, and takes it out again.
- `plugins.rs` reads plugins ([docs/PLUGINS.md](../docs/PLUGINS.md)) and keeps what the owner allowed;
  `plugins/install.rs` downloads them, `plugins/panels.rs` shows their pages. A page of a plugin or of the browser is
  never framed in the main window, and `only_main` in `main.rs` refuses every command to any other window.
- Send to Dev passes only the task's id to Claude, which reads the task through `get_task`. Text written by agents
  never gets into a command line.

## Build

Needs Node.js 22.12 or newer and Rust 1.93 or newer; on Windows also the Visual Studio C++ build tools.

```
npm ci
npm run tauri dev      # run it; also works on a Mac, for development
npm run tauri build    # on Windows: the installer, in src-tauri/target/release/bundle/nsis
```

Tests: `cargo test` in `src-tauri` (after `npm run build`, whose output the app embeds), and
`node scripts/check.mjs <path of the built app>`, which runs the app on scratch data and talks to it as Claude Code does.
The ignored test connects the real Claude Code and changes its settings, so leave that one to CI.

CI builds the installer on every pull request and push to `main`: open the run and download `architect-windows`.
The installer is not signed, so Windows SmartScreen warns before it runs.

## Data

`%APPDATA%\Architect\projects.json`. Set `ARCHITECT_HOME` to a scratch folder to test without touching it.
On a Mac it uses its own folder, never the Mac app's data.
