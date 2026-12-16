# Architect

Native macOS app (SwiftUI, macOS 14+, Swift package). Read `docs/PLAN.md` for the product,
decisions and milestones. The clickable design reference is linked at the top of it.

- Build: `swift build`. Run: `swift run Architect`. Check: `swift run Architect --check`.
- Source is in `Sources/Architect`. Keep one view per file.
- `Store` is the single source of truth and saves to Application Support on every change.
- Work one milestone at a time, in the order in `docs/PLAN.md`. Build after every change.
- Terminals are owned by a background daemon (the same binary run as `Architect --daemon`), so they
  survive quitting the app. The socket protocol is the doc comment in `Sources/Architect/Daemon.swift`.
  After changing `Daemon.swift`, stop the old daemon (`pkill -f "Architect --daemon"`); the app starts
  a new one. `swift run Architect --check` is the headless smoke test of daemon plus client.
- Agents reach the app two ways, both through `hooks.sock`: Claude Code hooks, and the MCP server
  (`Architect --mcp`). Both are installed per project folder by `HookInstaller`.
- Never test against the real data: run test instances with `ARCHITECT_HOME=<scratch dir>` and stop
  only the processes you started.
