# Architect

Native macOS app (SwiftUI, macOS 14+, Swift package). Read `docs/PLAN.md` for the product,
decisions and milestones. The clickable design reference is linked at the top of it.

- Build: `swift build`. Run: `swift run Architect`. Check: `swift run Architect --check`.
- Source is in `Sources/Architect`, one folder per feature (`main.swift` and `Resources/` stay at the top). Keep one view per file.
  - `App/`: app entry, window, sidebar, project tabs, welcome wizard, `--check`
  - `Core/`: models, `Store`, paths, preferences, git, polling, drag and drop, notifications
  - `Agents/`: hook server and installer, MCP server, agent capture, Claude scan, Send to dev with
  - `Terminal/`: daemon and its client, terminal panes, Sessions tab
  - `Tasks/`, `Decisions/`, `Code/`, `Browser/`, `Overview/`, `Skills/`, `Runs/`, `Runtime/`, `Architecture/`, `Disk/`: one tab each
  - `Theme/`: palette, theme settings, shared controls
  - `Settings/`: the Settings window and its shortcut editor, built from the declared settings
  - `Remote/`: paired computers: the helper's client, their projects, files, terminals and scans (`Far*`), sidebar rows, pairing
  - `Plugins/`: plugins from Git or a folder: reading, install and review, panels and their bridge
- `windows/` is the separate Windows app (Tauri: Rust and TypeScript), see `windows/README.md`. It reads the same
  `projects.json`, hook payloads and MCP tool calls: change those formats, or the tool texts, in both apps.
- `link/` is the Rust crate that connects and pairs computers, used by both apps: a library in the Windows app, the
  helper `architect-link` in this one (`cargo build` in `link`). `docs/REMOTE.md` says how it all fits together.
- `Store` is the single source of truth and saves to Application Support on every change.
- Work one milestone at a time, in the order in `docs/PLAN.md`. Build after every change.
- Terminals are owned by a background daemon (the same binary run as `Architect --daemon`), so they
  survive quitting the app. The socket protocol is the doc comment in `Sources/Architect/Terminal/Daemon.swift`.
  After changing `Daemon.swift`, stop the old daemon (`pkill -f "Architect --daemon"`); the app starts
  a new one. `swift run Architect --check` is the headless smoke test of daemon plus client.
- Agents reach the app two ways, both through `hooks.sock`: Claude Code hooks, and the MCP server
  (`Architect --mcp`). Both are installed per project folder by `HookInstaller`.
- Never test against the real data: run test instances with `ARCHITECT_HOME=<scratch dir>` and stop
  only the processes you started.
