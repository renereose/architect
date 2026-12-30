# Changelog

All notable changes are listed here, in the form of [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- Go to Next Waiting Terminal (⇧⌘U, in the File menu): goes to the terminal, in any project, where Claude has a question or has finished and you have not looked yet. Press it again for the next one.

### Changed

- Notifications say which terminal they are about and how Claude's last message starts, and a click opens that terminal. Each terminal has its own, so one no longer replaces another's in the same project, and it goes away once you look at the terminal. Claude finishing in a terminal of the project on screen that is not shown as a pane is told too.

## [0.8.1] - 2026-12-28

### Fixed

- The "Drop to add to Claude's prompt" overlay no longer stays on a terminal after a file is dropped on it.
- Terminals no longer stay with an old copy of the app without a word after an update, which made macOS ask for permissions in that copy's name (such as "Architect-0.3.1-backup"). Without open terminals the switch happens by itself; with open ones, a notice offers it.
- Remote: a terminal that the PC took back keeps its size there. Changing the text size or the window on the Mac could still resize it, which garbled what Claude draws.
- Windows 0.4.2: the PC no longer takes a terminal that you just opened on the Mac. It did when its window showed the empty Sessions tab of that project.
- Windows 0.4.1: Show here takes a terminal back from a paired Mac also when it has printed much, as Claude does. The PC could stay covered by "Another window of Architect shows this terminal", with nowhere to type.

## [0.8.0] - 2026-12-24

### Added

- Choose what each paired Mac may use on your PC: everything, or only the projects in some folders, without terminals, Claude and web servers. In Architect on the PC: Settings › Remote access, for the next Mac before you pair it, and for each paired one with Access…. Macs paired before keep everything.
- Settings › Remote access on the Mac: pair another computer, see how each paired one is connected, reconnect it or remove it.

### Changed

- The projects of a paired PC now show in the Mac's own tabs, instead of the Windows app's interface: the board, terminals, code with search, changes and branches, agent runs, runtime, architecture and disk. Folders of the PC are chosen in a Mac window too. Both computers need the new version: 0.8.0 on the Mac, 0.4.0 on the PC.
- Windows: the app looks like the Mac app: the same window layout, sidebar, header and tabs, controls, colors and type on every screen.

### Fixed

- The editor marks every changed part of a file with Windows line endings, not only the first.
- Windows: the Code tab shows which files and lines changed since the last commit, and offers Compare with HEAD. It always said "No changes".

### Known limits

- Working on a paired PC is tested by programs, not yet by hand on many PCs. Please report what does not work.
- When the two computers cannot reach each other directly, the encrypted traffic passes through the public relays of iroh, which are meant for testing: they cannot read it, but may be slow or away.

## [0.7.1] - 2026-12-23

### Changed

- A new app icon: the compass that stands as an A, redrawn with a needle on one leg and a pencil on the other.

## [0.7.0] - 2026-12-23

### Added

- Pair another computer: work on the projects of your Windows PC from the Mac. In Architect on the PC, choose Settings › Remote access › Start pairing; on the Mac, choose Pair Another Computer… and type the six digits. No account, nothing to set up in the router. The PC's projects are in the sidebar, with their tasks, terminals, files and Claude sessions, and its web servers open in the Mac's Browser tab through the encrypted connection. See [docs/REMOTE.md](docs/REMOTE.md).
- Continue a project of the Mac on the paired PC, from its right-click menu: the PC gets the code through git, and the tasks from the Mac.

### Known limits

- Needs Architect for Windows 0.3.0 or newer on the PC.
- When the two computers cannot reach each other directly, the encrypted traffic passes through the public relays of iroh, which are meant for testing: they cannot read it, but may be slow or away.

## [0.6.0] - 2026-12-21

### Added

- Storage: the sidebar's bottom row shows the free space on the disk and opens a sheet with developer storage on the whole Mac. It has views for your projects, their git worktrees, package caches (Node.js, Rust, Godot, Python, Go, Gradle and Maven, Xcode, CocoaPods, Homebrew), build folders next to your projects, installed versions, Claude transcripts of folders that are gone, Docker, and large cache folders it does not know. Every row says what cleaning costs, folders go to the Trash, and "Clean all" covers only what downloads again or rebuilds. See [docs/FEATURES.md](docs/FEATURES.md).
- Worktrees in Storage say whether main already has their commits, and "Remove merged" removes those that have nothing uncommitted. Their branches are kept.
- A notice when the disk falls under 10 GB free, at most once a day (`storage.warnBelowGB`).
- The Disk tab recognises Godot and Rust build data, and has "Clean build data…" for what git ignores.
- Task descriptions show headings, lists, quotes and code blocks as such, instead of as plain text with their markdown signs.
- The board's single-key shortcuts can be changed to another single key in Settings › Keyboard.

### Changed

- The "Unclaimed Docker data" row and its sheet are now the Docker view of Storage, with "Remove unused" for stopped containers, dangling images and the build cache. Volumes are never removed in bulk.

## [0.5.1] - 2026-12-19

### Fixed

- Architect no longer crashes at start when a project opens on the Overview, as reported on macOS 26.

## [0.5.0] - 2026-12-19

### Added

- Terminals and panes come back after Quit and Stop All Terminals, a crash or a restart of the Mac: every project's shells open again in their folders, with their names, order and pane layout. A pane Claude ran in keeps its place and offers Resume. Other programs that ran are not started again. The pane layout now also survives a plain quit.

## [0.4.0] - 2026-12-19

### Added

- "What's new" after an update: the first start of a new version shows what changed since the version you had, from this changelog. Help › What's New in Architect… shows every version. See [docs/FEATURES.md](docs/FEATURES.md#updates).
- Arrange terminal panes as in iTerm2: drag a pane by its header, or a terminal straight from the sidebar, onto any side of another pane, and it splits that pane there. A 2×2 grid, or a pane split sideways inside a stack, now works. The sidebar's right-click menu opens a terminal beside the focused pane on any side, not only the right.

### Fixed

- Option types the keyboard's special characters in a terminal, such as @ (Option-2 on many layouts). The `terminal.optionAsMeta` setting is now off by default; Option-Left and Option-Backspace still move and delete by word.

## [0.3.1] - 2026-12-18

### Fixed

- Claude Code is found when `~/.zshrc` puts it on the PATH, as its installer does with `~/.local/bin`. Settings no longer says the claude command is missing, and connecting a project registers its MCP server again.
- Plugin commands get the PATH from `~/.zshrc` too.

## [0.3.0] - 2026-12-18

### Added

- A command palette on ⇧⌘P. Every action is a command with an id, and every shortcut can be changed.
- Settings are declared once and kept in `settings.json`, which applies as soon as you save it. A project can override them in `<project>/.architect/settings.json`. See [docs/SETTINGS.md](docs/SETTINGS.md).
- A rebuilt Settings window: sections, search, live previews of the terminal and the editor, a shortcut editor, and theme import (Architect JSON, iTerm2 `.itermcolors`, Ghostty) and export. The welcome wizard asks the settings flagged for it.
- Tasks modelled on an issue tracker: ids such as ARC-12, triage of what agents file, priority, labels, estimate, due date, sub-tasks, relations and blocked, activity with comments, and a detail view. See [docs/TASKS.md](docs/TASKS.md).
- Board views: saved views, filter chips, grouping with swimlanes, a list layout, and single-key actions (`c`, `j`, `k`, `s`, `p` and more) that can be rebound.
- Cycles (waves, or dated sprints with rollover, a record and a chart), milestones, and "Start cycle".
- Agent tools `get_task`, `comment_task`, `add_cycle` and `add_milestone`; `add_task` and `update_task` take priority, labels, estimate, parent, `blocked_by`, assignee, cycle and milestone. A Claude session that starts in a project is handed its open tasks.
- Code tab: search across files (⇧⌘F), git marks in the gutter, compare with HEAD, go to line (⌃G), preview tabs, autosave, and settings for font, indentation, wrapping, minimap and more.
- A Changes panel in the Code tab: every changed file with its diff, stage, unstage, revert and commit, and a read-only view against the branch point.
- Terminals: settings for font, cursor, scrollback, shell, arguments and environment; find (⌘F); ⌘-click on links and file paths; names; moving focus between panes and moving panes; zoom; equalize; reordering in the sidebar.
- A status mark per Claude terminal: working, needs input, ready. The daemon also spots Claude's folder-trust and permission dialogs in its output and reads from its title whether it works, so the marks work where hooks say nothing; another running program gets a mark too (with Henrik Peinar, PR #1).
- Resume Claude sessions: when a terminal goes away while Claude runs in it (the daemon stopped, a crash, a restart), the sidebar, the empty Sessions tab and its task offer to open it again with `claude --resume`. Contributed by Henrik Peinar (PR #1).
- Project Settings… sets the command a project starts Claude with, such as an alias for a second account; Send to dev, Resume, the MCP registration, Agent runs and Send to dev with follow it. Contributed by Henrik Peinar (PR #1).
- The Browser tab can use an installed Chromium browser (Chrome, Chromium, Brave, Edge, Arc, Vivaldi, Opera, or another app you pick) over its debugging port.
- A notice when a newer release is out, with its notes and a download. See [docs/FEATURES.md](docs/FEATURES.md#updates).
- Plugins: Git repositories with a `plugin.json` that add themes, commands, icons, languages, snippets, settings and shortcuts; panels (a project tab, an Overview card or a terminal pane button) in a web view with a permissioned bridge; and a public index in `plugins/index.json`. See [docs/PLUGINS.md](docs/PLUGINS.md).
- Appearance settings: density (compact, regular, roomy), text size, tab names and reduce motion. Short transitions between states, and a toast for "saved", "sent to dev" and "copied".
- The project tab bar shows names where there is room and the rest in an overflow menu; tabs can be hidden and reordered (Settings › General › Tabs, or right-click the bar).
- Settings for the tab a project opens on, whether a plain quit keeps terminals running, which Claude notices you get and their sound, and the browser's home page and console.

### Changed

- The board has seven statuses: From agents, Backlog, Ready, In dev, Review, Done and Canceled.
- One scale for type, spacing, corner radii and control heights across the app. The Overview reflows its cards by width, and every tab uses the same empty state.
- Rows that only took clicks can be reached and activated by keyboard; icon-only buttons have labels for VoiceOver.
- ⌘+, ⌘- and ⌘0 in a terminal change the terminal font size setting, so every terminal follows.

### Fixed

- Edge labels in the Architecture graph no longer overlap each other.

## [0.2.0] - 2026-12-16

Coming from 0.1.0: choose "Quit and Stop All Terminals" before replacing the app, and do not go back to 0.1.0
with the same data.

- Six themes for the app, terminals and editor, your own themes in Settings, and icon tabs.
- A welcome wizard on first run.
- Deleting a task, decision or project asks first. A `projects.json` that cannot be read is kept, not replaced.
- A second copy of the app on the same data steps back instead of taking over.
- Projects can be renamed and reordered.
- Drag cards between columns; proposed decisions can be rejected.
- macOS notifications when Claude finishes or waits for you.
- A full task editor, and "Send to dev with" a slash command or an agent.
- Code tab: ⌘N opens an untitled tab that asks for its name on save; new file, new folder, rename and move to Trash.
- A new terminal takes the focused pane's place; panes split to the right (⌘D) and downwards (⇧⌘D).
- The sidebar shows a Claude session's topic before its terminal is opened.
- Lower energy use: GPU-drawn terminals, and polling that stops while no window is visible.

## [0.1.0] - 2026-12-16

First release.

- Projects, terminals owned by a background daemon, and agent capture through hooks and MCP.
- Git branches and worktrees, a Monaco code editor, and disk usage.
- Agent runs, skills and agents, runtime (Docker and ports), architecture map, browser, and overview.

[Unreleased]: https://github.com/renereose/architect/compare/v0.8.1...HEAD
[0.8.1]: https://github.com/renereose/architect/compare/v0.8.0...v0.8.1
[0.8.0]: https://github.com/renereose/architect/compare/v0.7.1...v0.8.0
[0.7.1]: https://github.com/renereose/architect/compare/v0.7.0...v0.7.1
[0.7.0]: https://github.com/renereose/architect/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/renereose/architect/compare/v0.5.1...v0.6.0
[0.5.1]: https://github.com/renereose/architect/compare/v0.5.0...v0.5.1
[0.5.0]: https://github.com/renereose/architect/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/renereose/architect/compare/v0.3.1...v0.4.0
[0.3.1]: https://github.com/renereose/architect/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/renereose/architect/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/renereose/architect/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/renereose/architect/releases/tag/v0.1.0
