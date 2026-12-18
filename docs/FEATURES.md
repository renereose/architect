# Features

A tour of Architect per tab. Screenshots are from 0.2.0, in the Monokai Pro theme, with demo data. Back to the [README](../README.md).

Tabs are icons in the header; ⌘1 to ⌘9 pick one. The sidebar (⌘B) lists projects, folds per project and shows each project's terminals and Claude session topics. Every terminal has a status mark: idle, running, Claude working (animated), Claude waiting for your answer (also for its folder-trust and permission dialogs), Claude finished and ready for review, or finished and reviewed.

## 📋 Tasks

![Tasks board](images/tasks.png)

A board with five columns: From agents, Ready, In dev, Review, Done. Agents file cards through the MCP server; you add your own. Drag cards between columns. Deleting asks first.

**New task** opens a full editor: title, description, column, and files or images dropped in, which become paths Claude reads. Save, or Save and Send to Dev (⇧⌘↩).

![Task editor](images/task-editor.png)

**Send to dev** starts a `claude` session in a new terminal with the task as its prompt. **Send to dev with**, per board and per task, starts Claude plain, with a slash command (such as `/work`, with the task as its text) or as an agent. It lists the commands and agents of the project, your user folder and enabled plugins.

## 🖥️ Sessions

![Sessions](images/sessions.png)

Terminals (SwiftTerm, drawn by the GPU) are owned by a background daemon, so they survive quitting the app. ⌘T opens a new terminal in the focused pane's place, and the one that was there keeps running in the sidebar. ⌘D splits the focused pane to the right, ⇧⌘D splits it downwards, and ⌘W closes the pane while its terminal keeps running. Files and images dropped on a pane are pasted as paths, which Claude Code turns into attachments. Notifications tell you when Claude finishes or waits for you. "Quit and Stop All Terminals" ends everything, daemon included.

**Resume.** Architect remembers which Claude session runs in each terminal (from Claude's SessionStart hook, and Send to dev picks the session id itself). When a terminal goes away while Claude runs in it, because the daemon was stopped or crashed or the Mac restarted, the session stays in the sidebar under its project with a **Resume** button, which opens a new terminal in the same folder running `claude --resume <id>` (with the project's own Claude command). The Sessions tab lists them when no terminal is open, and a task in dev or review has **Resume** on its card (**Show terminal** while its session still runs). Killing a terminal, or Claude exiting in it, ends the session on purpose: it is not offered. Right-click > Forget hides one.

## 💻 Code

![Code tab](images/code.png)

File tree on the left, tabs on the right, Monaco as the editor (highlighting only, no language services). ⌘P quick open, changed files marked from `git status`, text zoom (⌘+ ⌘- ⌘0), line wrap (⌥Z). The open file is re-read when it changes on disk, and never while it has unsaved edits; a bar asks which version to keep if both changed. Save with ⌘S.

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

- **Browser:** WebKit tabs per project sharing its cookies, forward, stop, progress, running servers in the address bar (⌘L ⌘R ⌘[ ⌘]), a console (⌥⌘J) and "send error to an agent as a task". Sign-in popups don't work.
- **Agent runs:** main session, subagents, model per agent, tokens, and the briefs and results passed between them, read from Claude Code's transcripts.
- **Runtime:** `docker ps`, `docker compose ps` and the processes in your terminals, with listening ports mapped to projects.
- **Disk:** each project's folder by the usual culprits (`node_modules`, `.build`, `target`, `dist`, caches, logs), git worktrees and Docker data. Delete actions always ask first; folders go to the Trash, and only when git ignores them.

## 🌿 Branches and worktrees

The header shows the current branch. Its menu switches branch (refusing over uncommitted changes), lists and creates worktrees, and makes one the active folder for terminals, Send to dev and the editor.

## 🎨 Themes and first run

![Themes](images/themes.png)

Six built-in themes color the app, terminals and editor; Settings (⌘,) edits copies. Under General, "Show tab names" names every tab in the top bar instead of only the current one (also View > Show Tab Names).

![Settings](images/settings.png) ![Welcome](images/welcome.png)

The welcome wizard runs on first start (Help > Welcome to Architect opens it again): theme, whether to connect Claude Code, and the first projects.
