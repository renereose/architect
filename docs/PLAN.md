# Architect: build plan

Design reference (clickable mockup): https://claude.ai/artifact/2TNvMtgoQMd1iswzxRWmmD
Written spec derived from it: `docs/DESIGN.md` (read this instead of the mockup). Style
reference for window chrome, sidebar and terminal panes: `docs/style-reference.png` (kept out of
git, it shows other projects; `DESIGN.md` describes it). How to build, test and release:
`docs/DEVELOPMENT.md`.

A native macOS app (SwiftUI, macOS 14+). Every project in the sidebar is persistent and has
its own terminals, task board, decisions log, agent views, runtime status, architecture
diagram and browser.

## Decisions so far

- Native SwiftUI, built as a Swift package so it runs with `swift run` and opens in Xcode.
- Windows gets a separate Tauri app in `windows/` (decided 2026-12-22) with projects, board, terminals and agents. It
  shares formats with this app, not code. See `windows/README.md`.
- A Mac works on a PC's projects in its own tabs, with that PC's data over a direct encrypted connection, paired by a
  6-digit number (2026-12-23). A project lives on one computer. The PC
  says per Mac whether it may use everything or only the projects in some folders, then without terminals, because a
  terminal reaches the whole PC (2026-12-23). See `docs/REMOTE.md`.
- The app replaces Rex: it embeds its own terminals rather than driving Rex Server.
- Browser pane uses WebKit (WKWebView) by default. Chromium is not embedded: the `browser.engine` setting makes
  the tab drive an installed Chromium browser over the DevTools protocol, on a profile of Architect's own.
- Agents report to the app through an MCP server they call themselves; hooks are the passive
  second channel. Both are installed per project folder, never globally.
- Data lives in `~/Library/Application Support/Architect/` for now.
- Every setting is declared once and kept in `settings.json` (`docs/SETTINGS.md`); every action is a command with a
  rebindable shortcut.
- Plugins add data and panels, never code that Architect runs: only a command line the owner allowed runs, and a
  panel's page runs in a web view that reaches the app through a permissioned bridge (`docs/PLUGINS.md`).

## Milestones

1. **Shell (done).** Sidebar of projects, add a folder,
   tabs, working Tasks board and Decisions log, JSON persistence.
   Clicking a task card opens a sheet to edit its title and description; cards preview the description.
2. **Terminals (done; typing, split and close not yet checked by hand).** Embed a terminal per session (SwiftTerm via Swift Package Manager is the
   simple start; libghostty is the alternative). Show a project's active terminals under
   it in the sidebar. Then move session ownership into a small background daemon so
   sessions survive quitting the app. "Quit and Stop All Terminals" in the app menu ends them and the daemon too.
3. **Agent capture (done).** Two channels, both set up for a project when it is added (and for a
   worktree when it becomes active):
   - An MCP server (`Architect --mcp`, registered in Claude Code's local scope for the folder and
     pre-allowed in `.claude/settings.local.json`) with `add_task`, `list_tasks`, `update_task` and
     `propose_decision`. Its instructions tell the agent to file plan steps and decisions unasked.
     This is the channel that works in practice.
   - Claude Code hooks in `.claude/settings.local.json` (PostToolUse on TodoWrite/TaskCreate/
     TaskUpdate/ExitPlanMode, SubagentStop, SessionStart) posting JSON to the app's socket. Claude
     Code 2.1.347 ships with its todo tools off, so the task hooks rarely fire; they stay for plans
     and for the agent-run data milestone 7 needs.
   "Send to dev" starts a `claude` session in a new terminal with the task as its prompt.
   Resume (added 2026-12-17; not yet clicked through by hand): each project remembers the Claude sessions run in
   its terminals (`claudeSessions` in `projects.json`, the last 30): the SessionStart hook names the session of
   the terminal whose shell started it, and Send to dev passes `--session-id`. One whose terminal is gone while
   Claude ran in it gets a Resume button in the sidebar, the empty Sessions tab and its task's card, which types
   `<claude command> --resume <id>` into a new terminal in the session's folder. See `Terminal/Resume.swift`.
   Project Settings (the project's menu in the sidebar) holds per-project options, saved with the project in
   `projects.json`. The first is the Claude command, e.g. a shell alias such as `claude-personal` for a second
   account: Send to dev types it, the MCP server is registered through it, and the Runs tab and the Send to dev
   choices read the config folder it sets (`CLAUDE_CONFIG_DIR`, asked from the shell). App-wide options stay in
   `settings.json`.
4. **Git branch and worktree switcher (done; menu actions not yet clicked through by hand).** The header shows the project's current branch; a
   menu on it switches branch (`git switch`), lists worktrees (`git worktree list`), creates
   one, and makes a worktree the project's active folder, so new terminals, "Send to dev" and
   the code viewer open there. Shells out to `git`; refuses to switch over uncommitted changes
   rather than stashing for you.
5. **Code editor (done; not yet checked by hand).** A "Code"
   tab in the VS Code layout: file tree of the active worktree on the left, tabs of open files with
   syntax highlighting on the right, quick-open by name (⌘P), changed files marked from
   `git status`, and the open file re-read when it changes on disk. Files can be edited (decided
   2026-12-15; it was read-only before) and are saved with ⌘S, never by themselves. Agents write to the same files, so
   a file with unsaved edits is never reloaded and a save never goes over a version it was not based on: a bar over
   the editor asks which one to keep. Closing a file or quitting with unsaved edits asks too. The editor is
   Monaco 0.52.2 in a WKWebView, bundled in `Sources/Architect/Resources/monaco` (12 MB), with
   its language services off (highlighting only).
6. **Disk usage (done; menus, confirmations and the delete actions not yet tried by hand).** What each project costs in disk space, and where: its folder broken down by
   the usual culprits (`node_modules`, `.build`, `target`, `dist`, caches, logs), its git
   worktrees, and its Docker images, volumes, containers and build cache (matched to the project
   through compose labels, from `docker system df -v`), plus agent transcripts and temp files.
   A per-project total in the sidebar, a sorted breakdown in a tab, a machine-wide "unclaimed"
   bucket for Docker data no project owns, and reveal-in-Finder / delete actions that always ask first.
   Folders go to the Trash, and only when git ignores them; Docker deletes never force.
   The Disk tab shows only the project's own storage; all Docker data on the machine (unclaimed first, then
   per project) opens from the sidebar footer.
7. **Agent runs (done; node selection and the session menu not yet clicked by hand).** Read from
   Claude Code's session transcripts (polled, no hooks needed): main session, subagents, model per
   agent, tokens, and the briefs and results passed between them.
8. **Skills & agents (done; node selection not yet clicked by hand).** Parse `.claude/commands`, `.claude/agents`, `.claude/skills` and
   draw which command calls which agents and which skills they use.
9. **Runtime (done; the buttons, dialogs and log sheet not yet clicked by hand, Docker cards only tested on fixtures).** Poll `docker ps` / `docker compose ps` and the processes in the app's own
   terminals; map listening ports to projects.
10. **Architecture (done; the Generate button and a real agent-written map not yet tried).** Generate a service graph from compose files, package scripts and
   imports (an agent writes `.architect/architecture.json`; the app renders it and
   overlays runtime status).
11. **Browser (done; typing an address and the send-as-task button not yet tried by hand).** WKWebView tabs per project with its own data store; console capture; "send
   error to an agent as a task".
12. **Overview (done; rows not yet clicked by hand).** First tab, a plain status page (the raccoon version was dropped):
   what needs the owner (proposed decisions, tasks to review, tasks from agents), the Claude sessions of the last
   10 minutes with their last tool call, task progress, uncommitted files, what is running, and the latest commits.
   Nothing is stored for it: it reads what the other tabs read, and each row opens the tab it came from.
13. **Look and comfort pass (done).** Rex-style shell: the sidebar hides (⌘B), resizes by its edge and folds per
   project; one header row with the tabs as icons, the current one with its name. Shared controls are in
   `Controls.swift`, colors in `Theme.swift`. ⌘1 to ⌘9 pick a tab, ⌘T and ⌘D open terminals, ⌘W closes the open
   file or the focused pane (the terminal keeps running) before the window.
   - Terminals: images and files dropped on a pane are pasted as paths (`DropFiles.swift`), which Claude Code turns
     into attachments. Image data without a file, temporary files and HEIC/TIFF are saved as a copy first.
   - Code: file icons, tab and tree menus, status bar, text zoom (⌘+ ⌘- ⌘0), line wrap (⌥Z).
   - Browser: forward, stop, progress, running servers in the address bar, ⌘L ⌘R ⌘[ ⌘], a console that filters and
     hides (⌥⌘J), and page dialogs and file pickers. Tabs per project (⌘T, ⌘W) that share its cookies; new-window links
     open one, and closing one frees its web view.
14. **Themes (done; the color pickers not yet tried by hand).** One theme colors the app, the terminals and the code editor.
   Six are built in (Architect Dark and Light, Monokai Pro, Dracula, Nord, Solarized Light); Settings (⌘,) picks one, or
   copies one into a theme of your own and edits its colors. See `docs/DEVELOPMENT.md`.
15. **Welcome wizard (done; picking folders in it not yet tried by hand).** First run only: theme, connecting to Claude Code
   (can now be switched off, also in Settings), and the first projects. Help > Welcome to Architect opens it again.
16. **Polish before 0.2.0 (done; dragging cards, the right-click menus and a real notification not yet tried by hand).**
   - Deleting a task, decision or project asks first and says what is lost. A damaged `projects.json` is kept, and the app says so.
   - A second copy on the same data steps back instead of taking over.
   - Cards can be dragged between columns. Proposed decisions can be rejected; they stay listed, so an agent
     that proposes the same one again is told.
   - Notifications when Claude finishes or waits for you. See `docs/DEVELOPMENT.md`.
   - "Send to dev" only mentions a plan for steps that came from one, and those cards no longer preview the whole plan.
   - Projects can be renamed, and moved up or down.
17. **Editor, files, panes and energy (done; ⌘N, Return and ⌘⌫ in the file tree, dropping files on the task editor,
    a real Send to dev with a command, and the GPU-drawn terminal under a live Claude session not yet tried by hand).**
   - "New task" opens the full task editor: title, description, column, dropped files, delete, and Save and Send to Dev.
   - "Send to dev with" a slash command or an agent, per board and per task. It lists those of the project, the user
     folder and enabled plugins. A command gets the task as its text; an agent is started with `claude --agent`.
   - Code tab: ⌘N opens an untitled tab that asks for its name on save; new file, new folder, rename and move to Trash. Nothing is ever replaced, and an open file keeps
     its unsaved edits when renamed.
   - A new terminal takes the focused pane's place. Panes split to the right (⌘D) and downwards (⇧⌘D).
     Panes are a tree of splits, as in iTerm2: a pane's header, or a terminal's row in the sidebar, dragged onto
     any side of a pane splits that pane there (a 2×2 grid, or a pane split sideways inside a stack).
   - Energy: terminals are drawn by the GPU, polling stops while no window can be seen and slows while another
     app is in front, and the hook server sleeps until an agent calls. See `docs/DEVELOPMENT.md`.
18. **Commands and settings (done).**
   - Every action is a command with an id (`App/Commands.swift`), listed in the command palette (⇧⌘P); every shortcut can
     be changed, and plugins add commands.
   - Every setting is declared once (`Core/Setting.swift`, `Core/Settings.swift`) and kept in `settings.json`, which applies
     when saved by hand. A project overrides them in `<project>/.architect/settings.json`. The Settings window (`Settings/`)
     and the welcome wizard are built from the declarations. See `docs/SETTINGS.md`. Eleven settings are declared but no
     code reads them yet (listed there).
19. **Tasks like an issue tracker (done).**
   - Ids (ARC-12), triage of what agents file, priority, labels, estimate, due date, sub-tasks, relations, blocked, activity
     and a detail view (`Tasks/TaskRules.swift`).
   - Saved views, filter chips, grouping with swimlanes, a list layout and single-key actions.
   - Cycles (waves or dated sprints with rollover and a record) and milestones (`Tasks/CycleRules.swift`).
   - Agents get `get_task`, `comment_task`, `add_cycle` and `add_milestone`, more fields on `add_task` and `update_task`,
     and a starting Claude session is handed the board. See `docs/TASKS.md`.
20. **Editor and terminals to standard (done).**
   - Code: search across files, git marks in the gutter, compare with HEAD, go to line, preview tabs, autosave and editor
     settings. A Changes panel with diffs, stage, revert and commit.
   - Terminals: settings, find, links, names, moving focus and panes, zoom, reordering, and a status mark for what Claude is
     doing (`Agents/WorkStatus.swift`).
21. **Chromium, updates and plugins (done).**
   - The Browser tab can drive an installed Chromium browser over its debugging port (`Browser/Chromium*.swift`).
   - Update notices from GitHub's latest release (`Core/Updates.swift`); no in-place install.
   - Plugins (`Plugins/`): themes, commands, icons, languages, snippets, settings, keys and panels with a permissioned
     bridge, and an index in `plugins/index.json`. See `docs/PLUGINS.md`.
   - The Architecture graph's edge labels no longer overlap.
22. **Resume and a Claude command per project (done; contributed by Henrik Peinar in PR #1; Resume not yet clicked
    through by hand).**
   - Claude sessions are remembered per project; one whose terminal went away while Claude ran is offered again with
     `claude --resume` in the sidebar, on the empty Sessions tab and on its task (`Terminal/Resume.swift`).
   - Project Settings… sets the command a project starts Claude with, such as an alias for a second account; Send to
     dev, Resume, the MCP registration, Agent runs and Send to dev with follow it (`Agents/ClaudeCommand.swift`).
   - The daemon spots Claude's dialogs (folder trust, permission) in its output and reads from its title whether it
     works, so the status marks also work where the hooks say nothing; another running program gets a mark too.
23. **What's new.**
   - `CHANGELOG.md` is the record per version. `release.sh` refuses a version without its section and copies the
     file into the app.
   - The first start of a newer version shows the sections since the version last run on this data
     (`Core/WhatsNew.swift`, `App/WhatsNewView.swift`); Help › What's New in Architect… shows them all.
24. **Terminals and panes come back (done; the Resume pane not yet looked at by hand).**
   - `terminals.json` holds every terminal (folder, name, order) and each project's pane tree, in step with the daemon's
     list (`Terminal/SavedTerminals.swift`). When the daemon was gone, shells start again under their old ids; a terminal
     Claude ran in is not started, and its pane offers Resume (`Terminals.bringBack`).

26. **Storage (done; simulators, worktree removal and Docker in bulk not yet tried by hand).** Numbered 26 because 25, ticket
    runs, is planned on its own branch. The Disk tab says what one project costs. Most developer storage belongs to no project: package
    caches, toolchains, simulators, browsers downloaded by test tools, and build folders in repositories that were never
    added. The sidebar footer's "Unclaimed Docker data" row becomes **Storage**: free space on the disk and what can be
    cleaned, always shown. It opens the Storage sheet, which replaces the Docker data sheet.
   - **Views of the sheet**, in a rail on the left, each with its total: Overview, Projects, Worktrees, Caches, Build
     folders, Versions, Claude, Docker (as today), Other, App caches. The code is in `Disk/Storage*.swift`.
   - **Caches** come from one built-in table, a row per known location: name, ecosystem, paths, what cleaning costs, and
     how to clean. Node.js (npm, pnpm, Yarn, Bun, the Playwright, Puppeteer, Cypress and Electron downloads), Rust (the Cargo
     registry and git checkouts), Godot (shader cache, export templates), Python (pip, uv, Poetry), Go, Gradle and Maven,
     Xcode (DerivedData, archives, device support, simulator caches), CocoaPods, Homebrew. Adding a tool is one entry.
   - **Other** and **App caches** are every folder over 100 MB in `~/.cache` and in `~/Library/Caches` that the table does
     not know. On the first
     Mac measured, the largest single item (19 GB) was one of these. It can be revealed and moved to the Trash, and is never
     part of "Clean all".
   - **Build folders** are `node_modules`, `target`, `.godot`, `.build`, `.venv` and the like, found in the folders your
     projects sit in and in folders you choose (`storage.scanFolders`), without the projects' own worktrees. A folder counts only next to its marker file
     (`package.json`, `Cargo.toml`, `project.godot`), and shows when the repository was last changed, so old ones can be
     picked together.
   - **Versions** are things you installed and may still need, one row each: Node versions (nvm, fnm, Volta), Rust
     toolchains, Python versions (pyenv), simulator runtimes, Godot export templates per version. Never cleaned in bulk.
   - **Worktrees** lists every project's git worktrees and says whether main already has their commits. "Remove merged"
     removes those with nothing uncommitted, without force, and keeps their branches.
   - **Claude** is transcripts of folders that no longer exist. Temp files are not scanned yet.
   - **Cleaning.** Every row says what cleaning costs: "downloads again", "rebuilds", or "has to be installed again". Folders
     go to the Trash, so they can be put back. A tool's own command runs only where the Trash cannot do it (Docker,
     simulators, worktrees). "Clean all" covers only rows that download again or rebuild, lists them with sizes first, and asks once.
     Only paths from the table, from a build folder scan or from the two cache folders can be removed at all.
   - **Measuring** runs when the sheet opens and at most once a day in the background, never on every launch; the last
     result is kept, so the footer has a number at once.
   - **The Disk tab** gets the same marker rule (so Godot and Rust projects show their build data) and a "Clean build
     data" button for what git ignores.
   - **Low on space.** A notification when the disk falls under 10 GB free (`storage.warnBelowGB`), at most once a day.
     A click on it does not open the sheet yet.
   - **Waves:** (1) the sheet with caches and cleaning, (2) build folders and the Disk tab, (3) versions, Claude
     leftovers, Docker in bulk and the warning.
   - **Not now:** a map of the whole disk (DaisyDisk and GrandPerspective do that), cleaning on a schedule, entries added
     by plugins, anything outside developer storage.

## Later

Git worktree per task, cross-project "needs you" inbox, cost per task,
saved workflows, ports/env panel, session search, CLAUDE.md editor.
