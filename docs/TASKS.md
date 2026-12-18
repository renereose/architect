# Tasks

The Tasks tab is each project's board. It is modelled on an issue tracker such as Linear: a project has a key, a task is an issue numbered within it, and agents file work the same way you do. Back to the [README](../README.md).

## The task

| Field | Notes |
| --- | --- |
| Id | `ARC-12`: the project's key and a number. The key is, by default, the first three letters of the project's name (`TSK` when it has fewer than two). Numbers are given once and never reused, also after a task is deleted. |
| Title and description | The description is markdown, with an edit and a preview switch. It is part of the prompt when you send the task to dev. |
| Status | From agents, Backlog, Ready, In dev, Review, Done or Canceled. |
| Priority | None, Low, Medium, High or Urgent. |
| Labels | Free text, several per task. |
| Estimate | Points: 1, 2, 3, 5 or 8. |
| Due date | A day. It is stored as the start of that day in your time zone, so moving to another time zone can shift it by a day. |
| Assignee | You, or how Send to dev starts Claude on it: plain Claude, a slash command such as `/work`, or an agent by name. |
| Parent and sub-tasks | A task can be a sub-task of another. A parent shows "2/5": done sub-tasks of those not canceled. A task cannot be its own ancestor. Moving a parent to Done while it has open sub-tasks asks first. Deleting a parent keeps its sub-tasks, without a parent. |
| Relations | Blocks / blocked by, related, and duplicate of / duplicated by. A relation is stored once, on the task it starts from, and shown on both. |
| Cycle and milestone | See below. |
| Activity | A line for each change, with who made it (you, or the agent's session name, or a plugin), and comments. The last 200 lines are kept. |
| Session | While a task is In dev from an agent running in one of Architect's terminals, the task links to that terminal. |

A task is **blocked** while any task that blocks it is neither Done nor Canceled. Only direct blockers count. Send to dev on a blocked task asks you to confirm first, and only tasks in From agents, Backlog and Ready can be sent.

Click a task to open it in full: title edited in place, description, activity with a comment field, and its properties beside it. Space peeks at a task without leaving the board. New tasks start as a draft until you create them (⌘↩), or create them and send them to dev (⇧⌘↩).

## Triage

Agents file tasks into **From agents**. Each task there has a bar to accept it into Backlog or Ready, decline it with an optional reason (it becomes Canceled and the reason is kept as a comment), or cancel it as a duplicate of another task. If the project's cycle setting "add accepted tasks to the active cycle" is on, an accepted task with no cycle goes into the active one.

## Views

- **Layouts.** A board of columns, or a list with a heading per group.
- **Grouping.** By status, priority, assignee, label, cycle or milestone. A second level makes swimlanes on the board and sub-headings in the list. Dropping a card into a group gives it that group's value; into a label group the label is added and the one it came from is kept.
- **Filter chips.** Search (title, description, labels and id) and a chip per field: status, priority, assignee, label, cycle, milestone, has a blocker, filed by an agent. A chip keeps the tasks with any of its values; chips combine with "and".
- **Order** inside a group: manual (the one dragging sets), priority, created, updated or due date. **Completed** limits Done and Canceled tasks to the past day, the past week, all or none; Canceled tasks are hidden unless you show them. Cards and rows can show or hide the id, priority, description, labels, assignee, estimate, due date and sub-tasks.
- **Saved views.** The tabs above the board: All, Active (Ready, In dev and Review), Backlog, My tasks, Agent tasks and Needs triage, then your own. A change to the filters or options can be saved as a view of your own. The board's current state is kept with the project.
- A new task made while a group or a one-value filter is in force starts with that value.

## Keys

The board's keys are commands, so each is in the command palette (⇧⌘P) and can be rebound in Settings › Keyboard. They act while the board is in front, the main window has focus, and no sheet, palette or text field has the keyboard.

| Key | Action |
| --- | --- |
| `c` | New task |
| `j` / `k`, `↓` / `↑` | Next or previous task |
| `←` / `→` | The task in the column on the left or right |
| `Return` | Open the task |
| `Space` | Peek at the task |
| `Esc` | Close the peek, or clear the selection |
| `x` | Select the task (⌘-click and ⇧-click also select) |
| `⇧↑ ↓ ← →` | Extend the selection |
| `⌘A` | Select all in the group |
| `s`, `p`, `l`, `a`, `e`, `⇧D` | Set status, priority, labels, assignee, estimate, due date |
| `⌥⌘→` / `⌥⌘←` | Move the targeted tasks to the next or previous column |
| `⌘K` | Task actions |
| `⌘.` / `⇧⌘.` | Copy the task id / a branch name |
| `⌘⌫` | Delete the task, after asking |
| `/` or `⌘F` | Search |
| `f` | Add a filter |

The palette also has Switch Between Board and List, Show or Hide Canceled Tasks and Save View. Keys act on the whole selection when the task is in it, else on the task itself.

## Cycles

A cycle is a group of tasks worked on together. A task points at one cycle. The **active** cycle is the first that is not finished; the strip above the board shows it with its progress (by count and by points), days left and how many of its tasks are blocked.

- **A wave** has no dates. It is finished when it has tasks and all of them are Done or Canceled. Use waves for steps of a plan that depend on each other.
- **A sprint** has a start and an end date, and finishes when its end day has passed. At the end, its unfinished tasks move to the next cycle (one is made if there is none), and the cycle keeps a **record**: how many tasks it started with, how many were added later, how many were completed and how many rolled over. This runs when the app starts and when the day changes, so a cycle that ended while the app was closed hands its tasks on in order.
- **Settings per project** (in the cycles sheet): length in weeks (1 to 8, default 2), the weekday a cycle starts (default Monday), a cooldown of 0 to 28 days between cycles, how many upcoming cycles to keep created ahead (0 to 6, default none), and whether accepted tasks join the active cycle.
- **Start cycle** sends every Ready task of the active cycle that nothing blocks to dev, each in its own terminal, as Send to dev does.
- **The cycle page** shows the goal and dates, a chart of scope and completed over the days, the tasks by status, and the record once it ended. The chart counts tasks, and only those still in the cycle, so the chart of an ended cycle leaves out what rolled over.

## Milestones

A milestone is a named goal with an optional target date. Tasks of any cycle can point at one. The milestones sheet adds, renames, describes, dates and deletes them, and shows progress by count and by estimate.

## How agents use the board

Agents reach the board through the MCP server (`Architect --mcp`), which Architect registers per project folder. It holds no state: each call goes to the running app. The agent's session name appears in the task's activity. The server's instructions tell an agent to call `list_tasks` before planning, to move a task it works on to `dev` and to `review` when done (or to add one first if the work is more than a trivial fix), to read a task with `get_task` before starting it and to comment what was done, to file every step of a plan or follow-up as its own task, and to record design choices with `propose_decision`.

A Claude session that starts in a project is also handed its open tasks (at most 20, work in progress first) and that board rule, through the SessionStart hook.

| Tool | Arguments | What it does |
| --- | --- | --- |
| `add_task` | `title` (required), `detail`, `priority`, `labels`, `estimate`, `parent`, `blocked_by`, `assignee`, `cycle`, `milestone` | Files a task in From agents. A task with the same title that is still open is not added again. |
| `list_tasks` | `status` | One line per task: `id [status priority blocked cycle] title`. `status` limits it to one status. |
| `get_task` | `id` (required) | A task in full: fields, relations, sub-tasks, description and recent activity. |
| `update_task` | `id` (required), `status`, `comment`, and the optional fields of `add_task` | Changes the status and any field, with an optional comment. The status is one of backlog, ready, dev, review, done or canceled; an agent cannot set From agents. Moving to `dev` from an Architect terminal links the task to that terminal; leaving `dev` clears the link. |
| `comment_task` | `id`, `text` (both required) | Leaves a comment. |
| `add_cycle` | `name` (required), `goal`, `start`, `end` | Adds a wave, or a sprint when given both dates (`YYYY-MM-DD`). A name that exists is not added again. |
| `add_milestone` | `name` (required), `description`, `target` | Adds a milestone; `target` is `YYYY-MM-DD`. |
| `propose_decision` | `title`, `rationale` (both required) | Records a decision as proposed; you accept or reject it in the Decisions tab. A decision with the same title is not added again. |

Argument forms: an id is `ARC-12`. `labels` and `blocked_by` are comma-separated, and replace what was there; `none` clears `parent`, `blocked_by`, `assignee`, `cycle`, `milestone` and `estimate`. `priority` is none, low, medium, high or urgent; `estimate` is 1, 2, 3, 5, 8 or none; `assignee` is owner, claude, a `/command`, an agent name or none. `cycle` and `milestone` are names of ones that exist, made with `add_cycle` and `add_milestone`.

An agent that plans a series of dependent steps can file them as cycles: one `add_cycle` per wave, in order, then `add_task` with its `cycle` and `blocked_by`.

If Architect is not running, a tool call says so and records nothing. A folder that is not a project in Architect gets no board.
