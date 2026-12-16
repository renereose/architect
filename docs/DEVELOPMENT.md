# Development notes

What and why is in [PLAN.md](PLAN.md). This is how to work on it.

## Commands

| Command | Does |
| --- | --- |
| `swift build` | Debug build |
| `swift run Architect` | Runs the app |
| `swift run Architect --check` | Headless self-test in a throwaway folder, with its own daemon |
| `scripts/release.sh 0.1.0` | Builds, signs, self-tests and zips `dist/Architect.app` |
| `swift scripts/icon.swift` | Redraws the placeholder icon, `assets/AppIcon.icns` |

## How it fits together

One binary, four roles, picked in `main.swift`:

- **App** (no argument): the SwiftUI window. `Store` is the single source of truth and saves on every change.
- **`--daemon`**: owns every terminal, so they survive quitting the app. The socket protocol is the doc comment in `Daemon.swift`.
- **`--mcp`**: the MCP server Claude Code starts. It keeps no state and forwards each call to the app.
- **`--check`**: the self-test.

Agents reach the app two ways, both through `hooks.sock`: Claude Code hooks and the MCP server. `HookInstaller` sets up both per project folder, never globally.

The code editor is Monaco 0.52.2 in a web view, bundled in `Sources/Architect/Resources/monaco`. Terminals are drawn by SwiftTerm.

## Where data lives

`~/Library/Application Support/Architect/`: projects, tasks and decisions in `projects.json`, the two sockets, and `daemon.log`. Interface state such as the open tab is in user defaults, which the packaged app and `swift run` keep separately.

## Testing without touching real data

Set `ARCHITECT_HOME` to a scratch folder. It moves the data and both sockets, so the app, daemon and hooks of a test instance stay apart from yours:

    ARCHITECT_HOME=/tmp/arch-test swift run Architect

- Keep the path short: a Unix socket path can be at most 103 characters.
- Adding a real folder in a test instance still installs hooks there and registers the MCP server for it.
- Stop only the processes you started. The test daemon keeps running after the app quits.
- A test instance stays in the background, and SwiftUI ignores tap gestures (not buttons) on a click that would only activate a window. Bring the app to the front before deciding that a tap is broken.

## Things that bite

- **After changing `Daemon.swift`**, stop the old daemon (`pkill -f "Architect --daemon"`). This ends every open terminal. The app starts a new one.
- **Don't run the packaged app and `swift run` at the same time** on the same data. The last one started takes over `hooks.sock`, and each registers its own path as the MCP server.
- **Packaged resources**: SwiftPM's `Bundle.module` only looks beside the app bundle or in the build folder of the Mac that built it. `CodeEditor.swift` therefore looks in `Contents/Resources` first. Any new resource needs the same, plus a copy line in `scripts/release.sh`.
- **Plain `http://` pages** open in the packaged app only because of the App Transport Security keys that `release.sh` writes into `Info.plist`.

## Releasing

1. `scripts/release.sh <version>`. It stops if the self-test fails.
2. Open `dist/Architect.app` with a scratch `ARCHITECT_HOME`, and check the Code and Browser tabs. The self-test does not cover packaged resources.
3. Commit, then `git tag v<version>` and `git push origin main v<version>`.
4. `gh release create v<version> dist/*.zip --verify-tag --notes "…"`.

The signature is ad-hoc. Notarizing needs an Apple Developer ID certificate and a `notarytool` step in the script. Until then macOS blocks the first open, and can ask for folder permissions again after an update.

Builds are for the Mac's own architecture, so Apple silicon only so far.

## Known gaps

- Much of the interface has only been tested headlessly. PLAN.md says per milestone what has not been clicked through by hand.
- "Send to dev" introduces every task description as "one step of the plan below", which reads wrong for a description that is not a plan (`sendToDev` in `TasksView.swift`).
- Tasks captured from one Claude plan all carry the whole plan as their description, so their cards preview the same three lines.
- The icon is a placeholder.
