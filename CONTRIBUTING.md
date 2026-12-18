# Contributing

## Requirements

- macOS 14 or later.
- A Swift toolchain, from Xcode or the Command Line Tools.

## Build, run, check

    swift build
    swift run Architect
    swift run Architect --check

`--check` is a headless self-test of the daemon and the client. It takes about a minute, uses its own
temporary data folder, and must pass before a pull request is merged.

Test a running instance with its own data, never with yours:

    ARCHITECT_HOME=/tmp/arch-test swift run Architect

Keep the path short (a Unix socket path is at most 103 characters), and stop only the processes you
started. The test daemon keeps running after the app quits. More in `docs/DEVELOPMENT.md`.

## Folders

Sources are in `Sources/Architect`, one folder per feature. `main.swift` and `Resources/` stay at the top.

- `App/`: app entry, window, sidebar, project tabs, welcome wizard, `--check`
- `Core/`: models, `Store`, paths, preferences, git, polling, drag and drop, notifications
- `Agents/`: hook server and installer, MCP server, agent capture, Claude scan, Send to dev with
- `Terminal/`: daemon and its client, terminal panes, Sessions tab
- `Tasks/`, `Decisions/`, `Code/`, `Browser/`, `Overview/`, `Skills/`, `Runs/`, `Runtime/`, `Architecture/`, `Disk/`: one tab each
- `Theme/`: palette, theme settings, shared controls
- `Settings/`: the Settings window and its shortcut editor, built from the declared settings
- `Plugins/`: plugins from Git or a folder: reading, install and review, panels and their bridge

## Code conventions

- One view per file.
- `Store` is the single source of truth and saves on every change.
- Build after every change.
- A `ponytail:` comment marks a deliberate shortcut.
- Every polling loop waits with `pollPause` (`Core/Polling.swift`), never a plain sleep.
- After changing `Terminal/Daemon.swift`, stop the old daemon with `pkill -f "Architect --daemon"`.

## Proposing a change

- Open an issue first for anything large, and agree on the approach there.
- Keep pull requests small and about one thing.
- The pull request must say what was tested: the `--check` result, and what you clicked by hand.

## License

[MIT](LICENSE). By opening a pull request you agree that your change is released under it.
