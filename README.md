<div align="center">

<img src="docs/images/icon.png" width="128" alt="Architect icon">

# Architect

**One app for every project: terminals, tasks, decisions, code, browser and agent views, built for Claude Code. For Mac and Windows.**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue?logo=apple)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-arm64-lightgrey)
![Windows x64](https://img.shields.io/badge/Windows-x64-0078D4)
[![Mac v0.8.1](https://img.shields.io/badge/Mac-v0.8.1-green)](https://github.com/renereose/architect/releases/latest)
[![Windows v0.4.2](https://img.shields.io/badge/Windows-v0.4.2-green)](https://github.com/renereose/architect/releases/tag/windows-v0.4.2)
[![MIT license](https://img.shields.io/badge/license-MIT-brightgreen)](LICENSE)

[**Download for Mac**](https://github.com/renereose/architect/releases/latest) · [**Download for Windows**](https://github.com/renereose/architect/releases/download/windows-v0.4.2/Architect_0.4.2_x64-setup.exe) · [Project page](https://renereose.github.io/architect/)

<img src="docs/images/tasks.png" alt="The Tasks board in Architect" width="900">

</div>

Architect is a native SwiftUI app on the Mac, and a [Tauri app](windows/README.md) with the same tabs on Windows. Each project in the sidebar keeps its own terminals, task board, decisions log, code editor, browser, agent runs, runtime status and architecture diagram. Agents running in Claude Code file their plans and follow-ups on the board themselves, through an MCP server and hooks that Architect sets up per project folder. Every action is a command (⇧⌘P) with a shortcut you can change, every setting is in one file, and plugins can add themes, commands and panels.

> **Release status.** The current releases are **v0.8.1** for Mac and **v0.4.2** for Windows; [CHANGELOG.md](CHANGELOG.md) says what each version added. It is an early version: see the [limitations](#limitations) before relying on it.

## Features

| | | |
| --- | --- | --- |
| 📋 **Tasks**<br>A board like an issue tracker: ids (ARC-12), triage of what agents file, priority, labels, sub-tasks, cycles, saved views, single-key actions. | 🖥️ **Sessions**<br>Terminals owned by a background daemon, so they survive quitting the app. A mark shows what each Claude is doing: working, needs you, done. A Claude session whose terminal went away can be resumed. | 💻 **Code**<br>Monaco editor with a file tree, quick open (⌘P), search across files, git marks, and a Changes panel with side-by-side diffs to stage, revert and commit. |
| 🧭 **Overview**<br>What needs you: proposed decisions, tasks to review, live Claude sessions, commits. | ✅ **Decisions**<br>Agents propose, you accept or reject. Rejected ones stay listed. | 🧩 **Skills & agents**<br>A graph of the project's `.claude` commands, agents and skills. |
| 🗺️ **Architecture**<br>A service graph from `.architect/architecture.json`, with runtime status on top. | 🌐 **Browser**<br>WebKit tabs per project, or an installed Chromium browser. A console, and send an error to an agent as a task. | 🤖 **Agent runs**<br>Main session, subagents, models and tokens, read from Claude Code transcripts. |
| ⚙️ **Runtime**<br>Docker containers and the processes in your terminals, mapped to ports. | 💾 **Disk and Storage**<br>What each project costs, and developer storage on the whole Mac: caches, build folders, worktrees, versions, Docker, with safe cleaning. | 🌿 **Branches and worktrees**<br>Switch branch, list and create worktrees from the header. |

Also:

- **Command palette** (⇧⌘P): every action, tab, theme and project, and the commands of your plugins.
- **Settings** (⌘,): sections, search, live previews, a shortcut editor and a project scope, backed by one `settings.json` that applies when you save it. See [docs/SETTINGS.md](docs/SETTINGS.md).
- **Plugins**: Git repositories that add themes, commands, icons, languages, snippets, settings, shortcuts and panels. See [docs/PLUGINS.md](docs/PLUGINS.md).
- **A Claude command per project**: run an alias such as `claude-personal` instead of `claude`, for a second account. Send to dev, Resume and the board connection all use it.
- **Update notices**: Architect tells you when a new release is out, with its notes and a download.

## Your Windows PC, from your Mac

Pair the two with a 6-digit number, without an account. The PC's projects show in the Mac's sidebar and in the same tabs, and everything in them runs on the PC: terminals, Claude, git, and its GPU. A site you build there opens in the Mac's Browser tab as `localhost`, over the encrypted connection. For every paired Mac you choose on the PC whether it may use everything or only the projects in some folders. See [docs/REMOTE.md](docs/REMOTE.md).

<table>
<tr>
<td width="50%"><img src="docs/images/pc-browser.png" alt="A photo search site served on the PC, shown in the Mac's Browser tab"><br><sub><b>A site on the PC, seen on the Mac.</b> The server runs in a terminal of the PC.</sub></td>
<td width="50%"><img src="docs/images/windows-access.png" alt="The Windows app asking what a paired Mac may use"><br><sub><b>Access per Mac.</b> Everything, or only the projects in some folders.</sub></td>
</tr>
</table>

## On Windows

<img src="docs/images/windows-tasks.png" alt="The Tasks board in Architect for Windows" width="900">

The same tabs, board, themes, plugins and connection to Claude Code, in an app of its own. What differs is in [windows/README.md](windows/README.md).

## The tabs

A tour of every tab is in [docs/FEATURES.md](docs/FEATURES.md), and the task model and board in [docs/TASKS.md](docs/TASKS.md).

<img src="docs/images/sessions.png" alt="Three terminals split to the right and downwards, with Claude status marks in the sidebar" width="900">

<sub><b>Sessions.</b> Terminals that survive quitting the app, split to the right (⌘D) and downwards (⇧⌘D). The sidebar marks each Claude as working, needing you or done, and a running program with a triangle.</sub>

<table>
<tr>
<td width="50%"><img src="docs/images/task-editor.png" alt="Task detail"><br><sub><b>Task detail.</b> Description, properties, relations, sub-tasks and activity. Send to Dev from here.</sub></td>
<td width="50%"><img src="docs/images/overview.png" alt="Overview"><br><sub><b>Overview.</b> A plain status page; each row opens the tab it came from.</sub></td>
</tr>
<tr>
<td><img src="docs/images/code.png" alt="Code tab"><br><sub><b>Code.</b> Monaco, with changed files and lines marked from git.</sub></td>
<td><img src="docs/images/skills.png" alt="Skills and agents graph"><br><sub><b>Skills &amp; agents.</b> Which command calls which agent, and which skills it uses.</sub></td>
</tr>
<tr>
<td><img src="docs/images/decisions.png" alt="Decisions"><br><sub><b>Decisions.</b> Proposed by agents, accepted or rejected by you.</sub></td>
<td><img src="docs/images/architecture.png" alt="Architecture graph"><br><sub><b>Architecture.</b> Drawn from a map an agent writes into the project.</sub></td>
</tr>
<tr>
<td><img src="docs/images/changes.png" alt="Changes panel"><br><sub><b>Changes.</b> Every changed file, a side-by-side diff, stage and commit.</sub></td>
<td><img src="docs/images/palette.png" alt="Command palette"><br><sub><b>Command palette.</b> Every action with its shortcut (⇧⌘P).</sub></td>
</tr>
</table>

## Themes

One theme colors the app, the terminals and the code editor. Six are built in (Architect Dark and Light, Monokai Pro, Dracula, Nord, Solarized Light). Settings (⌘,) can copy one into a theme of your own and edit its colors, and imports themes from Architect, iTerm2 and Ghostty files. Plugins can add themes too.

<img src="docs/images/themes.png" alt="The task editor in Monokai Pro, Architect Light, Dracula and Nord" width="900">

<img src="docs/images/settings.png" alt="Theme settings" width="440"> <img src="docs/images/welcome.png" alt="Welcome wizard" width="440">

## How it talks to Claude Code

```mermaid
flowchart LR
    CC["Claude Code<br>in an Architect terminal"] -->|MCP: tasks, cycles,<br>milestones, decisions| MCP["Architect --mcp"]
    CC -->|hooks| HS["hooks.sock"]
    MCP --> HS
    HS --> APP["Architect app<br>board, decisions, notifications"]
    APP <-->|attach| D["Terminal daemon<br>owns the sessions"]
    D --> CC
    APP -->|"Send to dev"| D
```

- **MCP server.** Agents call `add_task`, `list_tasks`, `get_task`, `update_task`, `comment_task`, `add_cycle`, `add_milestone` and `propose_decision` themselves, and are told to keep the board true and to file plan steps and decisions unasked. A Claude session that starts in a project is handed its open tasks. Arguments are in [docs/TASKS.md](docs/TASKS.md#how-agents-use-the-board).
- **Hooks.** Claude Code hooks in `.claude/settings.local.json` post events to the app, which become notifications when Claude finishes or waits for you, and a working, needs-input or done mark on each Claude terminal. Claude's own permission and trust dialogs count as needing you too.
- **Send to dev.** Starts a Claude session in a new terminal with the task as its prompt. "Send to dev with" can instead start a slash command (for example `/work`, with the task as its text) or a named agent, from the project, your user folder or enabled plugins.

Both are installed per project folder, never globally, and can be switched off in Settings.

## Keyboard shortcuts

Every shortcut can be changed in Settings › Keyboard; these are the defaults.

| Keys | Action |
| --- | --- |
| ⇧⌘P | Command palette |
| ⇧⌘U | Next terminal waiting for you |
| ⌘, | Settings |
| ⌘1 to ⌘9 | Overview, Tasks, Sessions, Code, Browser, Agent runs, Skills & agents, Decisions, Runtime |
| ⌘B | Show or hide the sidebar |
| ⌘T | New terminal (in the Browser tab: new browser tab) |
| ⌘D, ⇧⌘D | Split the terminal to the right, downwards |
| ⌘W | Close the open file, browser tab or pane, else the window |
| ⇧⌘N | New window |
| ⌘N | New file in the Code tab |
| ⌘S | Save |
| ⌘P | Go to file |
| ⇧⌘F | Search in files |
| ⌃G | Go to line |
| ⌃⇧G, ⇧⌘E | Show changes, show files |
| ⌥Z | Wrap lines |
| ⌘+, ⌘-, ⌘0 | Editor text size (terminal text size while a terminal has focus) |
| ⌘F, ⌘K | Find in a terminal, clear it |
| ⌘[, ⌘] | Focus the previous or next pane (back and forward in the Browser tab) |
| ⌥⌘ and an arrow | Focus the pane in that direction |
| ⇧⌥⌘ and an arrow | Move the pane |
| ⇧⌘↩, ⌃⌘= | Zoom a pane, equalize panes |
| ⌘L, ⌘R, ⌥⌘J | Browser: address, reload, console |
| ⇧⌘↩ | In a new task: Create and Send to Dev |

The board has single-key actions (`c` new task, `j` and `k` move, `s` `p` `l` `a` `e` set a field, `⌘K` all actions): see [docs/TASKS.md](docs/TASKS.md#keys).

## Install

### Mac

Needs an Apple silicon Mac with macOS 14 or later. Coming from 0.1.0: choose "Quit and Stop All Terminals" first, and do not go back to 0.1.0 with the same data afterwards.

1. Download the zip of the [latest Mac release](https://github.com/renereose/architect/releases/latest) and unzip it.
2. Move `Architect.app` to Applications **before opening it**. Architect registers its own location with Claude Code, and macOS runs a downloaded app from a temporary one until it is moved.
3. Open it. The app is not notarized, so macOS blocks it the first time: go to System Settings → Privacy & Security and choose Open Anyway.

The first run asks for a theme, whether to connect your projects to Claude Code, and which folders to add. Connecting changes each project folder's setup: hooks in `.claude/settings.local.json`, and an MCP server in Claude Code's local scope. Switching it off in Settings, or removing the project, takes both out again.

Before updating, choose "Quit and Stop All Terminals" in the app menu. Terminals run in a background process that survives quitting, and it would otherwise stay on the old version.

### Windows

Needs Windows on x64, and Claude Code installed separately.

1. Download [Architect_0.4.2_x64-setup.exe](https://github.com/renereose/architect/releases/download/windows-v0.4.2/Architect_0.4.2_x64-setup.exe) and run it. Quit Architect first when you update.
2. The installer is not signed, so SmartScreen warns: choose More info, then Run anyway.
3. If Windows asks whether Architect may use the network, allow it on private networks. It is only used once you pair a Mac.

## Run from source

    swift run Architect

The Windows app is built from [windows/](windows/README.md).

Needs a Swift toolchain (Xcode or the Command Line Tools). You can also open `Package.swift` in Xcode. See [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for testing without touching your own data.

## Roadmap

Planned: a git worktree per task, a cross-project "needs you" inbox, cost per task, saved workflows, a ports and env panel, session search, a CLAUDE.md editor, notarized builds with in-place updates, and an Intel build. Details in [docs/ROADMAP.md](docs/ROADMAP.md).

## Limitations

- Not notarized or signed: macOS blocks the first open, and Windows SmartScreen warns.
- Apple silicon Macs and x64 PCs only. Updates are downloaded for you but installed by hand.
- Works with Claude Code only.
- Sign-in popups in the built-in Browser view don't work.
- Much of the interface has been tested headlessly but not clicked through by hand.

The full list is in [docs/ROADMAP.md](docs/ROADMAP.md#limitations).

## Docs

- [Project page](https://renereose.github.io/architect/): what Architect does, on one page
- [Features tour](docs/FEATURES.md): every tab with screenshots
- [Architect for Windows](windows/README.md): what differs, and how to build it
- [Working on another computer](docs/REMOTE.md): pairing, access, websites on the PC, security
- [Settings](docs/SETTINGS.md): how they work, where they live, and every setting
- [Tasks](docs/TASKS.md): the task model, views, keys, cycles, milestones, and the agent tools
- [Plugins](docs/PLUGINS.md): write, test, share and list a plugin; permissions and security
- [Roadmap and limitations](docs/ROADMAP.md)
- [Development notes](docs/DEVELOPMENT.md): how it fits together, testing, releasing
- [Contributing](CONTRIBUTING.md)
- [Build plan](docs/PLAN.md): decisions and milestones
- [Design spec](docs/DESIGN.md)

## Contributors

Thanks to [Henrik Peinar](https://github.com/hpeinar) for terminal status marks, session resume and a Claude command per project ([#1](https://github.com/renereose/architect/pull/1)). Pull requests are welcome: [CONTRIBUTING.md](CONTRIBUTING.md) has the rules.

## License

[MIT](LICENSE). The app bundles [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) and the [Monaco editor](https://github.com/microsoft/monaco-editor), both MIT; their license texts ship inside the app.
