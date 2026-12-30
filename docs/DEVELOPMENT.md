# Development notes

What and why is in [PLAN.md](PLAN.md). This is how to work on it.

## Commands

| Command | Does |
| --- | --- |
| `swift build` | Debug build |
| `swift run Architect` | Runs the app |
| `swift run Architect --check` | Headless self-test in a throwaway folder, with its own daemon |
| `scripts/release.sh 0.1.0` | Builds, signs, self-tests and zips `dist/Architect.app` |
| `swift scripts/icon.swift` | Redraws the icons of both apps, `docs/images/icon.png` and `mark.svg` |

## How it fits together

One binary, four roles, picked in `main.swift`:

- **App** (no argument): the SwiftUI window. `Store` is the single source of truth and saves on every change.
- **`--daemon`**: owns every terminal, so they survive quitting the app. The socket protocol is the doc comment in `Daemon.swift`.
- **`--mcp`**: the MCP server Claude Code starts. It keeps no state and forwards each call to the app.
- **`--check`**: the self-test.

Agents reach the app two ways, both through `hooks.sock`: Claude Code hooks and the MCP server. `HookInstaller` sets up both per project folder, never globally.

Only one copy of the app runs per data folder. A second one sees that `hooks.sock` is answered, brings the first forward and exits (`main.swift`).

The code editor is Monaco 0.52.2 in a web view, bundled in `Sources/Architect/Resources/monaco`. Terminals are drawn by SwiftTerm.

## Themes

A theme is a `Palette` (`Palette.swift`): 26 named colors and a dark or light flag. Built-in and custom themes are the same type, and the one in use colors the app, the terminals and Monaco.

- In views, use `Theme.…`, never a fixed color. `Preferences` is observable, so views redraw by themselves when the theme changes. `PromptTile` is the one exception: its colors are the same everywhere.
- Terminals and the editor are long-lived views, so they get the palette through `updateNSView`. The editor page receives it as `window.theme` when it loads and through `arch.theme` after that.
- The terminal's 16 ANSI colors are derived from the palette (`ansi`).
- A new color needs a `Slot`, a value in every built-in theme, and a row in `ThemeSettingsView.groups`. `--check` fails if one is missing, or if a built-in theme's text is too faint to read.
- Custom themes are in `settings.json`, with colors as `"#RRGGBB"`. One that leaves colors out gets them from Architect Dark or Light.

## First run

The welcome wizard (`WelcomeView.swift`) opens when there is no `projects.json`, and from Help > Welcome to Architect. Each step applies its choice at once, so it can be closed anywhere. To see it as a new user does, start with an empty `ARCHITECT_HOME`.

Connecting projects to Claude Code can be switched off there and in Settings. `Store.connectClaude` then takes the hooks and the MCP server out of every project.

## Notifications

Claude Code's `Stop` and `Notification` hooks become macOS notifications (`Notices.swift`): Claude finished, or is waiting for your answer. The title is the project, the subtitle the terminal's name, and a finished turn adds the start of `last_assistant_message`. Clicking one opens that terminal.

- The hooks only fire in Architect's own terminals, told apart by `TERM_PROGRAM`.
- Nothing is shown for a terminal you are looking at (`Terminals.inView`).
- There is one per terminal, taken back when the terminal is looked at or gets a new prompt.
- Go to Next Waiting Terminal (⇧⌘U) finds the same terminals without the notice: questions first, then finished ones, the longest waiting first.
- They need an app bundle. Under `swift run` the Dock icon bounces instead.

## Terminal status in the sidebar

Every terminal row ends in a mark (`Terminal/WorkStatusMark.swift`), so does the pane header, and a folded project
shows the most urgent one of its terminals (`WorkMark.rollUp`).

| Mark | Status | Where it comes from |
| --- | --- | --- |
| Turning arc | Claude is working | The `UserPromptSubmit` hook; without our hooks, Claude's title starting with its animated glyph (◐ ◑ in 2.1.351) |
| Filled ! | Claude is waiting for your answer | The `Notification` hook, or one of Claude's dialogs on screen (folder trust, permission: see `PromptScanner`). Cleared when you type into that terminal |
| Dot | Claude finished, not looked at yet | The `Stop` hook while that terminal was not on screen. Becomes a ring when you look at it |
| Ring | Claude waits for a prompt | A finished turn you have seen, or Claude's title starting with ✳ |
| Cross | Claude exited | The shell is in front again without a hook saying so (a crash, a kill) |
| Small triangle | Another program runs | The daemon's `busy` for anything but the shell and Claude: a server, a build, an editor |

- Hook events carry the terminal's id (`ARCHITECT_TERMINAL_ID` in its environment), so Claude sessions in one folder
  are told apart. `HookServer` also adds the sender's ancestors (`architect_pids`): an event from a Claude that Claude
  itself started (`claude -p` from a tool call) has the same id, and is dropped when two Claudes sit between the hook
  and the terminal's shell.
- The daemon reports `working` (Claude's title) and `asking` (a dialog in its output) in `list`; an opened terminal
  reads the title itself, so its mark does not wait for the next poll. What the hooks said wins over the title.
- The folder-trust dialog comes before any hook can run, so only the output shows it: the daemon looks for the dialogs'
  footers in the text, with escape sequences and whitespace taken out (Claude moves the cursor between words instead of
  writing spaces).
- A daemon started before `working` or `asking` existed does not send them. Until it is restarted ("Quit and Stop All
  Terminals"), its terminals miss what only the daemon can tell.
- Only Claude working animates, while it works; a running server keeps a still mark. See Energy.

## Energy

- **Terminals are drawn by the GPU** (`setUseMetal` in `Terminals.swift`). With SwiftTerm's default renderer a Claude session that animates cost about 19% of a processor core in a release build, with the GPU about 7%, and under 1% while its tab is not showing. Set `ARCHITECT_TERMINAL_CPU=1` to get the default renderer back, to compare or if drawing looks wrong.
- **Every poll waits with `pollPause`** (`Polling.swift`), never with a plain sleep. It waits three times as long while another app is in front, and for as long as no window can be seen. A new polling loop must use it too.
- **The hook server blocks in `accept`**: no timer. `stop()` wakes it with a connection of its own.
- To measure: `top -l 3 -s 5 -pid <pid> -stats pid,cpu` on a release build, and `GIT_TRACE=<file>` to count the git runs. Debug builds cost about twice as much, and print a "Metal FPS" line per second.

## Where data lives

`~/Library/Application Support/Architect/`: projects, tasks and decisions in `projects.json`, everything chosen in Settings in `settings.json`, the two sockets, and `daemon.log`. A `projects.json` or `settings.json` that can't be read is kept as `….broken`, `….broken-2` and so on, never overwritten. Interface state such as the open tab is in user defaults, which the packaged app and `swift run` keep separately.

## Testing without touching real data

Set `ARCHITECT_HOME` to a scratch folder. It moves the data and both sockets, so the app, daemon and hooks of a test instance stay apart from yours:

    ARCHITECT_HOME=/tmp/arch-test swift run Architect

- Keep the path short: a Unix socket path can be at most 103 characters.
- Adding a real folder in a test instance still installs hooks there and registers the MCP server for it.
- Stop only the processes you started. The test daemon keeps running after the app quits.
- A test instance stays in the background, and SwiftUI ignores tap gestures (not buttons) on a click that would only activate a window. Bring the app to the front before deciding that a tap is broken.

## Things that bite

- **After changing `Daemon.swift`**, stop the old daemon (`pkill -f "Architect --daemon"`). This ends every open terminal. The app starts a new one.
- **The packaged app and `swift run` can't run at the same time** on the same data: the second one exits. Each registers its own path as the MCP server when it starts. Version 0.1.0 does not check, so quit it first.
- **Packaged resources**: SwiftPM's `Bundle.module` only looks beside the app bundle or in the build folder of the Mac that built it. `CodeEditor.swift` therefore looks in `Contents/Resources` first. Any new resource needs the same, plus a copy line in `scripts/release.sh`. `CHANGELOG.md` is copied the same way, and `swift run` reads it from the checkout.
- **Plain `http://` pages** open in the packaged app only because of the App Transport Security keys that `release.sh` writes into `Info.plist`.

## Releasing

Every change people can see gets a line under Unreleased in `CHANGELOG.md` when it is merged. Then:

1. In `CHANGELOG.md`, move the lines under Unreleased to a new `## [<version>] - <date>` section and add its compare link at the bottom. That section is what "What's new" shows people who update, so write it for them. `scripts/release.sh <version>` stops if the section is missing, or if the self-test fails, and copies the changelog into the app.
2. Open `dist/Architect.app` with a scratch `ARCHITECT_HOME`, and check the Code and Browser tabs and Help › What's New in Architect…. The self-test does not cover packaged resources.
3. Commit, then `git tag v<version>` and `git push origin main v<version>`.
4. `gh release create v<version> dist/*.zip --verify-tag --notes "…"`.

For the Windows app, set the version in `windows/package.json`, `package-lock.json` and `src-tauri/tauri.conf.json`, `Cargo.toml` and `Cargo.lock`. After CI passed on `main`, download its artifact `architect-windows`, and `gh release create windows-v<version> <installer> --latest=false`: the Mac app asks GitHub for the release marked Latest, so that has to stay the Mac's. Then change the installer's link in `README.md` and twice in `docs/index.html`. CI also checks the window with a real mouse and photographs the app (`windows/scripts/pictures.mjs`, artifact `pictures`): the docs' `windows-*.png` come from there.

The signature is ad-hoc. Notarizing needs an Apple Developer ID certificate and a `notarytool` step in the script. Until then macOS blocks the first open, and can ask for folder permissions again after an update.

Builds are for the Mac's own architecture, so Apple silicon only so far.

## Known gaps

- Much of the interface has only been tested headlessly. PLAN.md says per milestone what has not been clicked through by hand.
- 0.1.0 can't read a `projects.json` that holds a rejected decision, and starts empty. Don't go back to it with the same data.
