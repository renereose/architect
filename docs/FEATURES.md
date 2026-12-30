# Features

A tour of Architect per tab. Screenshots are of 0.8.0 in the Architect Dark theme, with demo projects. The [Windows app](../windows/README.md) has the same tabs. Back to the [README](../README.md).

Tabs are icons in the header; ⌘1 to ⌘9 pick the first nine, in the order Overview, Tasks, Sessions, Code, Browser, Agent runs, Skills & agents, Decisions, Runtime. The sidebar (⌘B) lists projects, folds per project and shows each project's terminals and Claude session topics. Every action is also a command in the command palette (⇧⌘P), and every shortcut can be changed in Settings.

## 📋 Tasks

![Tasks board](images/tasks.png)

A board modelled on an issue tracker, with ids such as ARC-12. Agents file cards into **From agents** through the MCP server, and you triage them: accept into Backlog or Ready, decline with a reason, or mark as a duplicate. The other statuses are Ready, In dev, Review, Done and Canceled. Drag cards between columns. Deleting asks first.

A task has a priority, labels, an estimate, a due date, a parent and sub-tasks, relations (blocks, related, duplicate), an assignee, and an activity log with comments. A task blocked by an open task is marked, and Send to dev asks before starting it. Click a task to open it in full, or press Space to peek.

The board can be a list or columns, grouped by status, priority, assignee, label, cycle or milestone, with swimlanes. Filter chips, saved views and single-key actions (`c` new, `j` and `k` move, `s` `p` `l` `a` `e` set fields, ⌘K for all actions) work as in an issue tracker. **Cycles** group tasks into waves, or dated sprints that roll unfinished tasks over and keep a record; **milestones** group tasks across cycles. All of it is described in [TASKS.md](TASKS.md), with the tools agents use.

**New task** opens the task in full, as a draft: title, description (markdown), column and properties, and files or images dropped in, which become paths Claude reads. Create (⌘↩), or Create and Send to Dev (⇧⌘↩).

![Task detail](images/task-editor.png)

**Send to dev** starts a `claude` session in a new terminal with the task as its prompt. **Send to dev with**, per board and per task, starts Claude plain, with a slash command (such as `/work`, with the task as its text) or as an agent. It lists the commands and agents of the project, your user folder and enabled plugins. **Start cycle** sends every Ready, unblocked task of the active cycle to dev, each in its own terminal.

## 🖥️ Sessions

![Sessions](images/sessions.png)

Terminals (SwiftTerm, drawn by the GPU) are owned by a background daemon, so they survive quitting the app. ⌘T opens a new terminal in the focused pane's place, and the one that was there keeps running in the sidebar. ⌘D splits the focused pane to the right, ⇧⌘D splits it downwards, and ⌘W closes the pane while its terminal keeps running. Files and images dropped on a pane are pasted as paths, which Claude Code turns into attachments. Notifications tell you when Claude finishes or waits for you. "Quit and Stop All Terminals" ends everything, daemon included.

- **Status mark.** A terminal where Claude Code runs shows what it is doing, in the sidebar and the pane header: working, needs input (also for its folder-trust and permission dialogs, read from its output), or ready (a dot until you have seen it). Another program running in a terminal shows a small triangle. A folded project shows its most urgent mark. A starting Claude session is handed the project's open tasks.
- **Panes.** ⌘F finds in a terminal's scrollback. ⌘[ and ⌘] focus the previous and next pane, ⌥⌘ and an arrow focus the pane in that direction, and ⇧⌥⌘ and an arrow move the pane. ⇧⌘↩ zooms a pane, and ⌃⌘= equalizes them. Panes split as in iTerm2: drag a pane by its header, or a terminal from the sidebar, onto any side of a pane, and it takes the highlighted half of that pane, so any layout works, a 2×2 grid among them. Right-click a terminal in the sidebar to open it beside the focused pane on any side. Dragging the gap between panes resizes them; dragging terminals in the sidebar reorders them.
- **Names and links.** Double-click a terminal's name to rename it. ⌘-click on a web address opens it, on a path (also `file:line:column`) opens the file in the Code tab, and on a folder shows it in Finder.
- **Settings.** Font, size, line height, cursor, scrollback, shell, shell arguments, environment, bell, copy on select, Option as Meta, padding, GPU drawing and where a new terminal opens. A project can set its own shell, arguments and environment. See [SETTINGS.md](SETTINGS.md).
- **Resume.** Architect remembers which Claude session runs in each terminal (from Claude's SessionStart hook; Send to dev picks the session id itself). When a terminal goes away while Claude runs in it, because the daemon was stopped or crashed or the Mac restarted, the session stays in the sidebar under its project with a **Resume** button, which opens a new terminal in the same folder running `claude --resume <id>` (with the project's own Claude command). The Sessions tab lists them when no terminal is open, and a task in dev or review offers **Resume** in its detail and its context menu (**Show Terminal** while its session still runs). Killing a terminal, or Claude exiting in it, ends the session on purpose: it is not offered. Right-click > Forget hides one.
- **Coming back.** Architect also remembers every project's terminals and panes (`terminals.json`). After a plain quit they are as you left them. When the daemon was stopped or crashed or the Mac restarted, the next start opens new shells in the same folders, with the same names, order and pane layout; their output and the programs in them are gone. A pane Claude ran in keeps its place and shows **Resume**.
- **A Claude command per project.** Architect asks for it when you add a project, and offers the aliases, functions and programs for Claude found on your Mac; Project Settings… in the project's sidebar menu changes it later. It is what Architect runs instead of `claude`, for example an alias such as `claude-personal` for a second account. Send to dev, Resume, the MCP registration, the Agent runs tab and the Send to dev with menu all use it, and read that account's own config folder.

## 💻 Code

![Code tab](images/code.png)

File tree on the left, tabs on the right, Monaco as the editor (highlighting only, no language services). ⌘P quick open, ⌃G go to line (`line` or `line:column`), changed files marked from `git status`, changed lines marked in the gutter, text zoom (⌘+ ⌘- ⌘0), line wrap (⌥Z). A click on a search result opens the file as a preview tab that the next preview replaces; Return or a double click keeps it, and so does Keep Preview Tab in the palette. Autosave (after a pause, or when the editor loses focus), trimming trailing spaces, a final newline, font, indentation, minimap and more are settings. The open file is re-read when it changes on disk, and never while it has unsaved edits; a bar asks which version to keep if both changed. Save with ⌘S.

**Search in files** (⇧⌘F) replaces the tree with a panel: case-sensitive and regular-expression options, results grouped by file, up to 2,000 hits. It uses `git grep` in a repository (tracked and untracked files, `.gitignore` respected) and `grep` elsewhere.

**Compare with HEAD** shows the open file against its last commit, and Revert File to HEAD puts it back, after asking.

![Changes panel with a side-by-side diff](images/changes.png)

**Changes** (⌃⇧G) replaces the tree with every changed file, grouped as Staged, Changes and Untracked, with its line counts. Open a file to see its diff, side by side or inline, step through the changes (F7, ⇧F7), stage, unstage or revert a file, and commit with a message (⌘↩). There is no push and no amend, and a commit never gets a trailer. A switch shows everything on the branch since it left the main branch, read only.

From the tree's right-click menu and + buttons: **New File, New Folder, Rename, Move to Trash**. Keys follow VS Code: ⌘N opens an untitled tab that asks for its name when you save it, starting in the folder selected in the tree; Return renames, ⌘⌫ trashes. Nothing is overwritten, and an open file keeps its unsaved edits when renamed.

## 🧭 Overview

![Overview](images/overview.png)

What needs you: proposed decisions, tasks to review, tasks from agents. Also Claude sessions of the last 10 minutes with their last tool call, task progress, uncommitted files, what is running and the latest commits. Nothing is stored for it, and each row opens the tab it came from.

## 🧩 Skills & agents

![Skills and agents](images/skills.png)

Parses `.claude/commands`, `.claude/agents` and `.claude/skills` and draws which command calls which agents and which skills they use.

## ✅ Decisions

![Decisions](images/decisions.png)

Agents propose decisions with `propose_decision`; you accept or reject. Rejected ones stay listed, so an agent that proposes the same one again is told.

## 🗺️ Architecture

![Architecture](images/architecture.png)

Renders `.architect/architecture.json`, a service graph an agent writes from compose files, package scripts and imports (the Generate button asks for it), with runtime status overlaid.

## 🌐 Browser, 🤖 Agent runs, ⚙️ Runtime, 💾 Disk

Not shown, because they are empty with demo data.

- **Browser:** WebKit tabs per project sharing its cookies, forward, stop, progress, running servers in the address bar (⌘L ⌘R ⌘[ ⌘]), a console (⌥⌘J) and "send error to an agent as a task". With the built-in view, sign-in popups don't work. The `browser.engine` setting (also set per project) can instead use an installed Chromium browser: Chrome, Chromium, Brave, Edge, Arc, Vivaldi or Opera, or another app you pick. Architect starts it with a profile of its own and a debugging port, never your own profile, and drives it over the DevTools protocol. The page then shows in the browser's own window, with a button to bring it to the front, while the tab strip and console stay in Architect.
- **Agent runs:** main session, subagents, model per agent, tokens, and the briefs and results passed between them, read from Claude Code's transcripts.
- **Runtime:** `docker ps`, `docker compose ps` and the processes in your terminals, with listening ports mapped to projects.
- **Disk:** each project's folder by the usual culprits (`node_modules`, `.build`, `target`, `dist`, caches, logs), git worktrees and Docker data. Delete actions always ask first; folders go to the Trash, and only when git ignores them.
- **Storage** (the sidebar's bottom row, which shows the free space): developer storage on the whole Mac, in views. Overview, your projects, their git worktrees with whether main already has their commits, package caches (npm, pnpm, Yarn, Bun, Cargo, pip, Gradle, Xcode, Homebrew and more), build folders next to your projects (`node_modules`, `target`, `.godot`, `.venv`), installed versions (Node, Rust toolchains, Python, Godot export templates), Claude transcripts of folders that are gone, Docker, and large cache folders it does not know. Every row says what cleaning costs: it downloads again, rebuilds, or has to be installed again. Folders go to the Trash; "Clean all" covers only what downloads again or rebuilds, and asks first with the list. "Remove merged" removes worktrees whose commits are all in main and that have nothing uncommitted, and keeps their branches. A notice warns when the disk falls under 10 GB free.

## 🖧 Your Windows PC

![The board of a project on a paired PC, in the Mac app](images/pc-tasks.png)

Pair a PC that runs Architect for Windows with a 6-digit number, and its projects show in the Mac's sidebar, in these same tabs. Files, git, terminals and Claude all run on the PC. A site you serve there opens in the Mac's Browser tab as `localhost`:

![A site served on the PC, in the Mac's Browser tab](images/pc-browser.png)

On the PC you choose per Mac whether it may use everything or only the projects in some folders. See [REMOTE.md](REMOTE.md).

## 🌿 Branches and worktrees

The header shows the current branch. Its menu switches branch (refusing over uncommitted changes), lists and creates worktrees, and makes one the active folder for terminals, Send to dev and the editor.

## 🎨 Themes, settings and first run

![Themes](images/themes.png)

Six built-in themes color the app, terminals and editor. Settings (⌘,) edits copies, and imports and exports themes (Architect JSON, iTerm2 `.itermcolors`, Ghostty).

![Settings](images/settings.png) ![Welcome](images/welcome.png)

Settings has sections, a search, live previews of the terminal and the editor, a shortcut editor, and a project scope. Every setting is kept in `settings.json`, which applies as soon as you save it. See [SETTINGS.md](SETTINGS.md).

The welcome wizard runs on first start (Help > Welcome to Architect opens it again): theme, the settings flagged to be asked, whether to connect Claude Code, and the first projects.

## ⌨️ Command palette

![Command palette](images/palette.png)

⇧⌘P lists every command, such as tabs, themes, projects, Code and Terminal actions and the board's actions, and runs the one you pick. Recently used commands come first.

## 🧩 Plugins

Git repositories with a `plugin.json` can add themes, commands, file icons, editor languages, snippets, settings, shortcuts, and panels (a project tab, an Overview card or a terminal pane button) that run in a web view with a permissioned bridge. Settings › Plugins installs, updates and removes them, and Browse lists the public index. See [PLUGINS.md](PLUGINS.md).

## 🔔 Updates

Architect asks GitHub for the latest release once a day (switch it off with `general.checkForUpdates`; "Check for Updates…" in the command palette asks at once). When a newer one is out, a notice shows its notes with Download, Skip This Version and Later. Download saves the zip to Downloads and reveals it; you replace the app by hand, after "Quit and Stop All Terminals". Nothing about you or your projects is sent. A build started with `swift run` has no version and does not check by itself.

After an update, the first start shows **What's new**: the sections of [CHANGELOG.md](../CHANGELOG.md) for every version since the one that last ran on this data, newest first. A first start shows the welcome wizard instead. Help › What's New in Architect… shows every version up to the running one. The last version seen is kept in `last-version` beside the data.
