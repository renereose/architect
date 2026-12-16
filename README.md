<div align="center">

<img src="docs/images/icon.png" width="128" alt="Architect icon">

# Architect

**One Mac app for every project: terminals, tasks, decisions, code, browser and agent views, built for Claude Code.**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue?logo=apple)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-arm64-lightgrey)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange?logo=swift)
[![Release v0.2.0](https://img.shields.io/badge/release-v0.2.0-green)](https://github.com/renereose/architect/releases/latest)
[![MIT license](https://img.shields.io/badge/license-MIT-brightgreen)](LICENSE)

<img src="docs/images/tasks.png" alt="The Tasks board in Architect" width="900">

</div>

Architect is a native SwiftUI Mac app. Each project in the sidebar keeps its own terminals, task board, decisions log, code editor, browser, agent runs, runtime status and architecture diagram. Agents running in Claude Code file their plans and follow-ups on the board themselves, through an MCP server and hooks that Architect sets up per project folder.

> **Release status.** The current release is **v0.2.0**; [CHANGELOG.md](CHANGELOG.md) says what is new. It is an early version: see the [limitations](#limitations) before relying on it.

## Features

| | | |
| --- | --- | --- |
| 📋 **Tasks**<br>Kanban board: From agents, Ready, In dev, Review, Done. Drag cards between columns. | 🖥️ **Sessions**<br>Terminals owned by a background daemon, so they survive quitting the app. | 💻 **Code**<br>Monaco editor with a file tree, quick open (⌘P), git status marks and file operations. |
| 🧭 **Overview**<br>What needs you: proposed decisions, tasks to review, live Claude sessions, commits. | ✅ **Decisions**<br>Agents propose, you accept or reject. Rejected ones stay listed. | 🧩 **Skills & agents**<br>A graph of the project's `.claude` commands, agents and skills. |
| 🗺️ **Architecture**<br>A service graph from `.architect/architecture.json`, with runtime status on top. | 🌐 **Browser**<br>WebKit tabs per project, a console, and send an error to an agent as a task. | 🤖 **Agent runs**<br>Main session, subagents, models and tokens, read from Claude Code transcripts. |
| ⚙️ **Runtime**<br>Docker containers and the processes in your terminals, mapped to ports. | 💾 **Disk**<br>What each project costs: `node_modules`, build output, worktrees, Docker. | 🌿 **Branches and worktrees**<br>Switch branch, list and create worktrees from the header. |

A tour of every tab is in [docs/FEATURES.md](docs/FEATURES.md).

<img src="docs/images/sessions.png" alt="Four terminals split to the right and downwards" width="900">

<sub><b>Sessions.</b> Terminals that survive quitting the app, split to the right (⌘D) and downwards (⇧⌘D).</sub>

<table>
<tr>
<td width="50%"><img src="docs/images/task-editor.png" alt="Task editor"><br><sub><b>Task editor.</b> Title, description, column, dropped files. Save, or Save and Send to Dev (⇧⌘↩).</sub></td>
<td width="50%"><img src="docs/images/overview.png" alt="Overview"><br><sub><b>Overview.</b> A plain status page; each row opens the tab it came from.</sub></td>
</tr>
<tr>
<td><img src="docs/images/code.png" alt="Code tab"><br><sub><b>Code.</b> Monaco, with changed files marked from git.</sub></td>
<td><img src="docs/images/skills.png" alt="Skills and agents graph"><br><sub><b>Skills &amp; agents.</b> Which command calls which agent, and which skills it uses.</sub></td>
</tr>
<tr>
<td><img src="docs/images/decisions.png" alt="Decisions"><br><sub><b>Decisions.</b> Proposed by agents, accepted or rejected by you.</sub></td>
<td><img src="docs/images/architecture.png" alt="Architecture graph"><br><sub><b>Architecture.</b> Drawn from a map an agent writes into the project.</sub></td>
</tr>
</table>

## Themes

One theme colors the app, the terminals and the code editor. Six are built in (Architect Dark and Light, Monokai Pro, Dracula, Nord, Solarized Light). Settings (⌘,) can copy one into a theme of your own and edit its colors.

<img src="docs/images/themes.png" alt="The task editor in Monokai Pro, Architect Light, Dracula and Nord" width="900">

<img src="docs/images/settings.png" alt="Theme settings" width="440"> <img src="docs/images/welcome.png" alt="Welcome wizard" width="440">

## How it talks to Claude Code

```mermaid
flowchart LR
    CC["Claude Code<br>in an Architect terminal"] -->|MCP: add_task, update_task,<br>list_tasks, propose_decision| MCP["Architect --mcp"]
    CC -->|hooks| HS["hooks.sock"]
    MCP --> HS
    HS --> APP["Architect app<br>board, decisions, notifications"]
    APP <-->|attach| D["Terminal daemon<br>owns the sessions"]
    D --> CC
    APP -->|"Send to dev"| D
```

- **MCP server.** Agents call `add_task`, `list_tasks`, `update_task` and `propose_decision` themselves, and are told to file plan steps and decisions unasked.
- **Hooks.** Claude Code hooks in `.claude/settings.local.json` post events to the app, which become notifications when Claude finishes or waits for you.
- **Send to dev.** Starts a Claude session in a new terminal with the task as its prompt. "Send to dev with" can instead start a slash command (for example `/work`, with the task as its text) or a named agent, from the project, your user folder or enabled plugins.

Both are installed per project folder, never globally, and can be switched off in Settings.

## Install

Needs an Apple silicon Mac with macOS 14 or later. Coming from 0.1.0: choose "Quit and Stop All Terminals" first, and do not go back to 0.1.0 with the same data afterwards.

1. Download the zip from [Releases](https://github.com/renereose/architect/releases) and unzip it.
2. Move `Architect.app` to Applications **before opening it**. Architect registers its own location with Claude Code, and macOS runs a downloaded app from a temporary one until it is moved.
3. Open it. The app is not notarized, so macOS blocks it the first time: go to System Settings → Privacy & Security and choose Open Anyway.

The first run asks for a theme, whether to connect your projects to Claude Code, and which folders to add. Connecting changes each project folder's setup: hooks in `.claude/settings.local.json`, and an MCP server in Claude Code's local scope. Switching it off in Settings, or removing the project, takes both out again.

Before updating, choose "Quit and Stop All Terminals" in the app menu. Terminals run in a background process that survives quitting, and it would otherwise stay on the old version.

## Run from source

    swift run Architect

Needs a Swift toolchain (Xcode or the Command Line Tools). You can also open `Package.swift` in Xcode. See [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for testing without touching your own data.

## Roadmap

Planned: a git worktree per task, a review and diff tab, a cross-project "needs you" inbox, cost per task, saved workflows, a ports and env panel, session search, a CLAUDE.md editor, notarized builds, an Intel build, update checks, terminal search and splitting terminals downwards. Details in [docs/ROADMAP.md](docs/ROADMAP.md).

## Limitations

- Not notarized: macOS blocks the first open.
- Apple silicon only, no update check.
- Works with Claude Code only.
- Terminals have no search.
- Sign-in popups in the Browser tab don't work.
- Much of the interface has been tested headlessly but not clicked through by hand.
- The icon is a placeholder.

The full list is in [docs/ROADMAP.md](docs/ROADMAP.md#limitations).

## Docs

- [Features tour](docs/FEATURES.md): every tab with screenshots
- [Roadmap and limitations](docs/ROADMAP.md)
- [Development notes](docs/DEVELOPMENT.md): how it fits together, testing, releasing
- [Contributing](CONTRIBUTING.md)
- [Build plan](docs/PLAN.md): decisions and milestones
- [Design spec](docs/DESIGN.md)

## License

[MIT](LICENSE). The app bundles [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) and the [Monaco editor](https://github.com/microsoft/monaco-editor), both MIT; their license texts ship inside the app.
