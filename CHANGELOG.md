# Changelog

All notable changes are listed here, in the form of [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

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

[Unreleased]: https://github.com/renereose/architect/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/renereose/architect/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/renereose/architect/releases/tag/v0.1.0
