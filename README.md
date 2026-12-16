# Architect

One Mac app that gives every project its own terminals, tasks, decisions, code editor, browser, agent views, runtime status and architecture diagram. Made for working with Claude Code: agents file their plans and follow-ups on the project's board themselves.

## Install

Needs an Apple silicon Mac with macOS 14 or later.

1. Download the zip from [Releases](https://github.com/renereose/architect/releases) and unzip it.
2. Move `Architect.app` to Applications **before opening it**. Architect registers its own location with Claude Code, and macOS runs a downloaded app from a temporary one until it is moved.
3. Open it. The app is not notarized, so macOS blocks it the first time: go to System Settings → Privacy & Security and choose Open Anyway.

The first run asks for a theme, whether to connect your projects to Claude Code, and which folders to add. Connecting changes each project folder's setup: hooks in `.claude/settings.local.json`, and an MCP server in Claude Code's local scope. Switching it off in Settings, or removing the project, takes both out again.

Before updating, choose "Quit and Stop All Terminals" in the app menu. Terminals run in a background process that survives quitting, and it would otherwise stay on the old version.

## Run from source

    swift run Architect

Needs a Swift toolchain (Xcode or the Command Line Tools). You can also open `Package.swift` in Xcode.

## Docs

- [Development notes](docs/DEVELOPMENT.md): how it fits together, testing, releasing, known gaps
- [Build plan](docs/PLAN.md): decisions and milestones
- [Design spec](docs/DESIGN.md)
