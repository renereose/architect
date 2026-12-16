# Architect: design spec

This file is derived from the mockup linked in PLAN.md (one artboard, "App window", 1440x960, file Main.dc.html) plus docs/style-reference.png, and should be regenerated if the mockup changes.

Mockup = dark, one window, all tabs are states of one interactive artboard. Sample project: `ledger-api`. Only one artboard exists; every tab is a state of it.

Built since, and overriding the spec below: window chrome, sidebar, header, tabs and the Sessions, Code and Browser
panes follow the style reference (milestone 13 in PLAN.md). Current colors and controls: `Palette.swift`, `Controls.swift`.

## Tokens
- Colors (mockup): window bg `#14161a`; sidebar bg / diagram canvas `#101216`; card/panel `#1b1e24`; nested card / inset `#14161a`; terminal & input bg `#0c0d10`; hairline border `#262a32`; selected row `#262a32`; tree guide line `#353a44`; button outline `#4a505c`; connector `#7d8696`.
- Text: primary `#e6e8ec`; secondary `#9aa1ad`; terminal text / body-on-card `#c9ced8`; error `#ff9a8a`; link `#6aa9ff` (hover `#9cc5ff`).
- Status/accent: orange `#f0a53a` (primary action, selected tab underline, open-task count, "working", terminal processes); blue `#9cc5ff` text, border `#2f5a94` (Docker, "running"); green `#5fd08a` (done/accepted/skills); grey `#4a505c` border / `#9aa1ad` text (stopped, superseded); orange pill border `#7a5a22`; agent border blue `#6aa9ff`.
- Primary button: bg `#f0a53a`, text `#1a1305`, weight 600, radius 6, min-height 44. Secondary: transparent, 1px `#4a505c`, text `#e6e8ec`, radius 6, min-height 44.
- Fonts: Inter 400/500/600 for UI; JetBrains Mono 400/500 for code, ids, paths, terminal. Base 14/20. Small 12 (meta), 11 (mono ids, sidebar last-line), 13 (diagram edge labels, session name), h1 22/28 weight 600.
- Radii: panels/cards 10, inner cards 8, rows/buttons/inset 6, pills 999. Card padding 12-16; section padding 24; grid gap 12; column gap 16.
- Pill: padding 4x10, 1px border, 12pt, radius 999, text same color as border family.
- Light surface used once (browser page preview): bg `#f4f5f7`, text `#1d2026`, secondary `#4a505c`, rows `#fff` with border `#d5d8de`, radius 8.

## Window & sidebar
- Window 1440x960, two columns: sidebar then main. No title bar or traffic lights drawn.
- Sidebar: width 248, padding 20x12, bg `#101216`, right border 1px `#262a32`, column gap 4.
- Header "PROJECTS": 12pt, uppercase, letter-spacing 0.08em, `#9aa1ad`, padding 0 8 12.
- Project row (button, full width, min-height 60, radius 8, padding 8x10, left-aligned): line 1 name (600) left, open-task count right (500, orange `#f0a53a`); line 2 status text 12pt `#9aa1ad`. Selected bg `#262a32`, else transparent. Click selects project and resets session to first.
- Projects and samples: ledger-api (feat/idempotency; "Docker + 4 terminal sessions"; 7), storefront (main; "Terminal: dev server"; 3), ingest-worker (fix/retries; "Docker: 2 containers"; 5), docs-site (main; "Not running"; 0), infra (main; "1 agent waiting on you"; 2).
- Under the SELECTED project only: terminal list indented, margin 0 0 6 10, padding-left 8, left border 1px `#353a44`, gap 2. Row = button, min-height 44, radius 6, padding 4x8, two lines: line 1 (13pt) name left e.g. `claude · idempotency`, `zsh · compose logs`, `zsh · npm run dev`, `zsh · tests`; status right 11pt (orange `working`, blue `running`). Line 2 last output line, JetBrains Mono 11pt `#9aa1ad`, one line, ellipsis, max-width 190 (e.g. `Edit src/middleware/idempotency.ts`, `ready on :5173`, `watching for changes`, `Waiting for your approval`). Click opens Sessions tab on that terminal; active row bg `#262a32` only while Sessions tab is showing.
- Empty project: text "No active terminals" 12pt `#9aa1ad`, padding 6x8.
- Footer note (top border 1px `#262a32`, margin-top 16, padding-top 12, 12pt `#9aa1ad`): "Sessions keep running when the window is closed. The orange number is open tasks."
- No add-project button, search, or sidebar toggle is drawn.

## Main header and Tab bar
- Header padding 20x24x0, bottom border 1px `#262a32`, gap 16. Row 1: project name h1; branch in mono 12pt `#9aa1ad`; right-aligned pills: blue "Docker: 3 containers up" (border `#2f5a94`, text `#9cc5ff`), orange "Terminal: 4 sessions" (border `#7a5a22`, text `#f0a53a`). These two pills are static text in the mockup.
- Tab bar below, wraps, gap 4. Order: Tasks, Sessions, Agent runs, Skills & agents, Decisions, Runtime, Architecture, Browser. Tab: min-height 44, padding 0 14, weight 500, no bg, 2px bottom border. Active: text `#e6e8ec`, underline `#f0a53a`. Inactive: `#9aa1ad`, underline transparent. Default tab Tasks.

## Tasks
- Intro (`#9aa1ad`, max 720): "Anything an agent plans or lists in a session lands in From agents. Send a task to dev and a session starts on it with the task as its brief."
- Kanban: grid of 5 columns, min 200 each, gap 12, top-aligned. Column: bg `#1b1e24`, radius 10, padding 12, gap 10; header label (600) left, count `#9aa1ad` right. Columns: From agents, Ready, In dev, Review, Done.
- Card: bg `#14161a`, 1px `#262a32`, radius 8, padding 10, gap 6: id (mono 11 grey, `T-15`), title (500), source line (12 grey). Cards with "Send to dev" (primary button, only in From agents and Ready) move to In dev with source "Session starting".
- Samples: From agents T-15 Add idempotency_keys table, T-16 Replay stored response on repeat request, T-17 Tests for concurrent retries (all "From claude · idempotency keys"); Ready T-12 Rate limit per API key, T-13 Export ledger as CSV ("Added by you"); In dev T-14 Idempotency keys on POST /payments ("claude working · 3 subagents"); Review T-11 Paginate GET /ledger ("Diff ready · 4 files"); Done T-09 Health check endpoint ("Merged yesterday").
- No add-task, drag, or edit UI is drawn.

## Sessions
- Section padding 24; grid auto-fit min 300, gap 12, top-aligned: two terminal panes then a side panel.
- Pane: bg `#0c0d10`, 1px border, radius 10, clipped. Border `#f0a53a` when it is the selected session, else `#262a32` (only sessions 0 and 1 have panes; selecting session 2 or 3 highlights nothing). Header strip bg `#1b1e24`, padding 8x12, 12pt: title left, status right (orange `working` / blue `running`). Body: mono 12/18, `#c9ced8`, padding 12, wrapping.
- Pane 1 title "claude · idempotency keys", working: prompt `> add idempotency keys to POST /payments`, then "● Plan" with 4 numbered steps (Add idempotency_keys table; Middleware reads Idempotency-Key header; Replay stored response on repeat; Tests for concurrent retries), "● Task(Explore) find payment handlers" / "⎿ 3 files, done in 14s", "● Edit src/middleware/idempotency.ts" / "⎿ +62 lines".
- Pane 2 title "zsh · docker compose logs api", running: `api-1  | listening on :8080`, `GET /health 200 2ms`, `POST /payments 201 48ms` (x2), `GET /ledger/42 200 9ms`.
- Side panel "Captured from this session" (bg `#1b1e24`, radius 10, padding 14): note "The plan on the left was picked up by a hook and filed as tasks."; three inset rows (bg `#14161a`, radius 6, padding 8x10): "4 tasks added to From agents", "1 decision proposed: store replayed responses for 24 hours", "1 subagent run recorded".
- No pane controls (split, close, maximise), tab strip, input field or cursor is drawn.

## Agent runs
- Heading row: "Run: add idempotency keys to POST /payments" (600) + meta "task T-14 · started 23:02 · 3 subagents · 2 models" (12 grey).
- Left: diagram canvas 824x384 (bg `#101216`, 1px `#262a32`, radius 10, scrolls horizontally). Nodes 184x80, bg `#1b1e24`, 1px border, radius 10, bold name + 12pt grey line. Main session (top centre, orange border): "Opus 5.5 · 41k tokens · working". Below, three children with arrows from a bus line: Explore (green border) "Haiku 5.5 · 9k tokens · done 14s"; Plan (green) "Opus 5.5 · 18k tokens · done 2m"; Tests (orange) "Haiku 5.5 · 6k tokens · running". Border: orange running, green done. Connectors 2px `#7d8696`, rounded, filled arrowheads.
- Right: "Messages" panel (`#1b1e24`, padding 14, min 280): items bg `#14161a`, radius 6: route (12 orange, "Main → Explore"), text, meta (mono 11 grey, "23:02 · brief"). Five items: Main→Explore "Find every handler that creates a payment." / Explore→Main "3 files, one shared helper." (result) / Main→Plan "Design the key store and replay rules." / Plan→Main "4 steps, 1 proposed decision." / Main→Tests "Write concurrent retry tests." (23:09 · running).

## Skills & agents
- Intro: "Read from this project's .claude folder: commands, agents and skills, and who calls whom. Shown here: what happens when you run /work."
- Flow diagram 1088x368, same node style (168x72): `/work` (command, orange border) --task--> `planner` (agent · Opus 5.5, blue `#6aa9ff` border) --plan--> splits to `implementer` (Sonnet 5.5, top) and `test-writer` (Haiku 5.5, bottom) --diffs--> joins to `reviewer` (Sonnet 5.5). Edge labels 13pt grey.
- Below, grid of cards (min 240, `#1b1e24`, radius 10, padding 14): name (mono 600) + kind right (Command orange, Agent blue, Skill green); model/used-by line (12 `#9cc5ff`); description (`#c9ced8`); uses line (12 grey). Eight cards: /work, planner, implementer, test-writer, reviewer, and skills repo-map, code-style, test-patterns (uses `.claude/skills/<name>`). Descriptions: planner "Reads the code and writes a step-by-step plan. Its steps become tasks."; implementer "Makes the code changes for one plan step at a time."; test-writer "Writes and runs tests for the step being built."; reviewer "Reviews the combined diff and sends back findings."

## Decisions
- Vertical list, max-width 860, gap 12. Card: bg `#1b1e24`, radius 10, padding 14x16: title (600) + status right (12pt); why (`#c9ced8`); source (12 grey). Status colors: Proposed orange, Accepted green, Superseded grey.
- "Proposed" card shows Accept (primary) and Reject (secondary, no handler); Accept flips it to Accepted and removes the buttons.
- Samples: "Store replayed responses for 24 hours" (Proposed by claude · idempotency keys · today 23:09; why "Long enough for client retries, short enough to keep the table small."); "Money is stored as integer minor units" (Accepted, "Added by you · linked to T-03"); "Redis for the job queue" (Accepted, "From claude · queue rewrite"); "Poll Postgres for jobs" (Superseded, "Added by you").

## Runtime
- Grid of cards, min 240, gap 12: bg `#1b1e24`, radius 10, padding 14, 1px border by origin (Docker `#2f5a94`, Terminal `#7a5a22`, Stopped `#262a32`). Name (600) + origin right (12pt, matching tone); command mono 12 `#c9ced8`; meta 12 grey; two equal secondary buttons: action + "Logs".
- Samples: api (Docker, `ledger-api-api-1 · :8080`, Up healthy, Restart); postgres (`postgres:17 · :5432`, Restart); redis (`redis:8 · :6379`, Up, Restart); web (Terminal, `npm run dev · :5173`, Session zsh 2, Stop); claude (Terminal, `claude · idempotency keys`, Working on T-14, Open); worker (Stopped, `npm run worker`, Exited code 1, Start).

## Architecture
- Intro: "Drawn from the compose file, package scripts and imports, then overlaid with what is running now. Blue border is Docker, orange is a terminal process, grey is stopped."
- Canvas 824x368, same node style (168x72, subtitle 12pt grey). Row 1: Web app (orange, "terminal · vite :5173") --HTTPS--> API (blue, "docker · :8080") --SQL--> Postgres (blue, "docker · :5432"). Row 2: Queue (blue, "docker · redis :6379") below API (API --enqueue--> Queue), Worker (grey `#4a505c`, "stopped · exit 1") right of Queue (Queue --jobs--> Worker), Worker --writes--> Postgres (arrow up).

## Browser
- Toolbar row (gap 8, wraps): back "←" and reload "↻" (44x44 outline buttons), read-only address field (flex, min-height 44, bg `#0c0d10`, 1px `#262a32`, radius 6, mono 12) `http://localhost:5173/payments`, orange pill "web · terminal :5173".
- Left: page preview (flex, min 480x480, bg `#f4f5f7`, radius 10, padding 32): "Payments" (20/600), line "Your project's page renders here, with this project's own cookies and logins.", two white rows "Payment #1042 · 48.00 EUR · settled", "Payment #1043 · 12.50 EUR · pending".
- Right panel (min 300, `#1b1e24`): "Console and network"; inset log (bg `#0c0d10`, mono 12/18) with `POST /payments 201 48ms` x2 (51ms second) and red `#ff9a8a` `TypeError: amount is undefined / at PaymentRow.tsx:31`; primary button "Send error to an agent as a task" (no handler); note "Agents in this project can open pages, read the console and take screenshots here to check their own work."

## Style reference (screenshot)
Existing terminal app; wins for window chrome, sidebar and Sessions tab visuals unless noted.
- Window very dark navy `#0D1117`, no visible title bar; traffic lights in sidebar top row beside small icon buttons (sidebar toggle, +).
- Sidebar ~250: project names are small semibold gray `#8B949E` headers. Terminals are rows under each project: 16pt rounded icon tile (dark with green prompt glyph = shell; orange = Claude session; green = npm), process name near-white and path gray on the same line, truncated. Selected row: full-width rounded pill `#21262D`. Projects with no terminals are only the header. Small icon buttons bottom-left and bottom-right.
- Main: terminals as side-by-side panes, radius ~10, 1px border `#21262D`, a few points of gap. Pane header: prompt glyph, process name near-white, path gray; the focused pane shows small gray controls on the right (split right, split down, pop out, maximise, close). Terminal text light gray mono on the same navy.
- Disagreements with the mockup: (1) bg `#0D1117` vs `#14161a`/`#101216`; (2) selected row `#21262D` vs `#262a32`; (3) sidebar project = bare gray header vs 60pt two-line card with count and status; (4) terminals shown for every project vs only the selected one; (5) terminal row = icon tile + name + path on one line vs two-line name/status and last output line; (6) pane header same navy with controls vs `#1b1e24` strip with status text and no controls; (7) pane border `#21262D` vs `#262a32`, gap few pt vs 12; (8) window chrome: traffic lights and icon buttons vs none; (9) sidebar 250 vs 248.

## Open questions
- Which wins on conflicts above (tokens in particular)? Suggested: screenshot for window chrome, sidebar rows and Sessions panes; mockup for everything else and for the orange accent. Mockup has no accent in the screenshot to compare.
- Do sidebar terminals show for all projects (screenshot) or only the selected (mockup)? Where do the open-task count, branch and run status go if projects become bare headers?
- Sessions: pane count, split/layout rules, focus behaviour, resize, keyboard shortcuts, where the "Captured from this session" panel lives with many panes, and what selecting session 2 or 3 shows are undefined.
- Sidebar: add-project (folder picker), remove, reorder, collapse, and the icon buttons' meanings are not drawn.
- Tasks: no add/edit/drag, no Review/Done actions; Reject, Restart/Stop/Start/Open/Logs, back/reload buttons have no defined behaviour.
- Header pills are static; unclear if they link to Runtime/Sessions.
- No light mode, hover/focus/pressed states, empty states (other than "No active terminals"), loading or error states, or window resize/minimum-size rules (mockup uses wrapping flex).
- Browser: only a fixed mock page; console/network tab split not drawn.
- Agent-run and flow diagrams are fixed layouts; auto-layout rules for arbitrary graphs undefined.
