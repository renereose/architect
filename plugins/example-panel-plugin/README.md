# Panels: a plugin's own web pages

A panel is an HTML page in a plugin's folder that Architect shows as a **project tab**, an **Overview card** or a
**button in a terminal pane's header** (which opens the page in a popover). The page runs in a shut-in web view and
talks to Architect only through `window.architect`, the bridge described below. Every call is checked against the
permissions you granted the plugin.

This folder is a working sample. It adds a "Task List" tab that lists the project's tasks, adds one and marks one done,
and an "Open tasks" Overview card with a count. It uses nothing but the bridge.

```
example-panel-plugin/
├── plugin.json            name, permissions and the two panels
├── panels/tasks.html      the tab
├── panels/tasks.js
├── panels/count.html      the Overview card
├── panels/count.js
├── panels/panel.css       shared styles, coloured by the theme
└── README.md              this file (not read by Architect)
```

Everything about plugins in general (where they live, installing, updating, the other files) is in
[example-plugin](../example-plugin/README.md).

Contents: [plugin.json](#panels-in-pluginjson) · [The page](#the-page) · [Theme colours](#theme-colours) ·
[The bridge](#the-bridge) · [Events](#events) · [Permissions](#permissions) · [What a panel cannot do](#what-a-panel-cannot-do)

## panels in plugin.json

```json
{
  "name": "example-panel-plugin",
  "title": "Example Panels",
  "permissions": ["tasks:read", "tasks:write"],
  "panels": [
    { "id": "tasks", "where": "tab", "title": "Task List", "icon": "list.bullet.rectangle", "page": "panels/tasks.html" },
    { "id": "count", "where": "overview", "title": "Open tasks", "icon": "number", "page": "panels/count.html", "height": 96 }
  ]
}
```

| Key | Type | Meaning |
| --- | --- | --- |
| `id` | text, required | Lowercase letters, digits and dashes, unique in the plugin. |
| `where` | text, required | `"tab"`: a tab of every project, after Architect's own. `"overview"`: a card in the Overview's right column. `"terminal"`: a button in each terminal pane's header that opens the page in a popover. |
| `title` | text, required | 1 to 40 characters: the tab's name, the card's heading, the button's tooltip. |
| `icon` | text, required | An SF Symbol: the tab's or button's icon. |
| `page` | text, required | The page, relative to the plugin's folder: segments of letters, digits, `.`, `-` and `_`, none starting with a dot, ending in `.html`. It must exist. |
| `height` | number | 60 to 800 points: the card's height, or the popover's. Defaults to 180. |

A panel that cannot be used leaves the whole `panels` list out, with the reason under the plugin in
**Settings › Plugins**; the rest of the plugin still works. A project's plugin shows its panels in that project only.

A tab of a plugin is remembered like any other tab. While its plugin is off, the project shows its Overview instead.

## The page

- It is loaded from `architect-plugin://<plugin name>/<page>`. Relative links work: `panel.css`, `tasks.js`,
  `img/logo.png` all come from the plugin's folder. Nothing else is served: no hidden files, no `..`, and no file that
  is a link pointing out of the plugin's folder.
- Inline `<script>` and `<style>` are allowed, as are `data:` and `blob:` addresses.
- It is a fresh page each time the panel is shown, with nothing kept: `localStorage`, cookies and caches go when the
  panel closes. Keep what must last in the project's tasks.
- Alerts, confirms, prompts, file pickers, new windows, downloads, the camera and microphone are all off.
- It cannot go to another address: links and forms that lead out of its own folder do nothing.

## Theme colours

Each colour of the current theme is a CSS variable on `<html>`, set before the page draws and changed when the theme
changes:

```css
body { background: var(--arch-bg); color: var(--arch-text); }
```

`--arch-window`, `--arch-bg`, `--arch-card`, `--arch-inset`, `--arch-line`, `--arch-selected`, `--arch-focus`,
`--arch-primary`, `--arch-text`, `--arch-secondary`, `--arch-accent`, `--arch-error`, `--arch-orange`,
`--arch-yellow`, `--arch-green`, `--arch-teal`, `--arch-blue`, `--arch-purple`, `--arch-selection`,
`--arch-comment`, `--arch-keyword`, `--arch-string`, `--arch-number`, `--arch-type`, `--arch-tag`,
`--arch-attribute`. What each is for is in [themes](../example-plugin/README.md#themesjson). `color-scheme` is set to
`dark` or `light` too, so form controls match.

## The bridge

`window.architect` is there before the page's own scripts run and cannot be replaced. Every call returns a promise.
A call that is not allowed, or goes wrong, rejects with an `Error` whose `message` says why, in plain words:

```js
try {
  await architect.tasks.add({ title: 'Write the docs' });
} catch (e) {
  console.log(e.message);  // "Not allowed: Example Panels was not granted tasks:write."
}
```

| Call | Needs | Returns |
| --- | --- | --- |
| `architect.project()` | nothing | `{ name, folder, activeFolder, key, panel, where }`: the project's name, its folder, the Git worktree in use (or the folder), the prefix of its task ids (`"ARC"`), and this panel's `id` and `where`. |
| `architect.theme()` | nothing | `{ dark, colors }`: the theme, `colors` by the names above without `--arch-`, as `#RRGGBB`. |
| `architect.permissions()` | nothing | The permissions granted, as a list of text. |
| `architect.tasks.list()` | `tasks:read` | Every task of the project: `[{ id, title, status, priority, labels }]`. `id` is like `"ARC-12"`; `status` is `inbox`, `backlog`, `ready`, `dev`, `review`, `done` or `canceled`; `priority` is `none`, `low`, `medium`, `high` or `urgent`. |
| `architect.tasks.add({ title, detail, status })` | `tasks:write` | The new task, as in `list`. `title` is required (1 to 300 characters); `detail` is optional text; `status` defaults to `inbox` ("From agents"). |
| `architect.tasks.setStatus(id, status)` | `tasks:write` | The task, as in `list`. `id` as in `list`; any status but `inbox`. |
| `architect.files.open(path, line)` | `files:read` | `true`. Opens a file of the project in the Code tab, at `line` if given. `path` is relative to the project's folder, or absolute inside it; a path that leads out of it (also through a link) is refused. The page never gets the file's contents. |
| `architect.terminal.run(line)` | `terminal:run` | `true` once it runs. Types one line of shell into a new terminal of the project and shows it. **You are asked each time**, with the exact line, unless you ticked "Always run this exact line" for that line before (or allowed it as one of the plugin's commands). Refused if you say no, if another request is waiting for you, or if the line has a line break or control character. |
| `architect.on(event, fn)` | see [Events](#events) | A function that stops listening. |

Changes to tasks are made in the plugin's name: their activity says `plugin · Example Panels`, and a task it adds
says "From plugin Example Panels".

## Events

`architect.on(event, fn)` calls `fn(detail)` each time:

| Event | Needs | `detail` |
| --- | --- | --- |
| `taskChanged` | `tasks:read` | A task that was added or changed, as in `tasks.list()`, or `{ id, removed: true }`. Comes after the page's own changes too. |
| `fileSaved` | `files:read` | `{ path }`, relative to the project's folder, when the Code tab saved a file of the project. |
| `agentStopped` | nothing | `{}`, when a Claude session in the project finished its turn. |
| `theme` | nothing | `{ dark, colors }`, when the theme changed (the CSS variables already have). |

An event the plugin may not hear is simply not sent.

## Permissions

| Permission | Lets its panels |
| --- | --- |
| `tasks:read` | read the project's tasks and hear when one changes |
| `tasks:write` | add tasks and change their status |
| `files:read` | open the project's files in the Code tab and hear when one is saved |
| `terminal:run` | ask you to run a line in a new terminal (and run the plugin's [commands](../example-plugin/README.md#commandsjson)) |
| `network` | load from and connect to http, https, ws and wss addresses |

You see every permission when you install, add, trust or update the plugin, each with a box: only what you tick is
granted. **Permissions…** in Settings › Plugins changes them later. An update that asks for a new permission keeps the
plugin on what it had until you tick the new one. Taking a permission back works at once.

## What a panel cannot do

- Run code in Architect: the page runs in WebKit's own sandboxed process, and reaches Architect only through the
  calls above, each checked against what you granted.
- Reach the network without `network`: every load that is not the plugin's own files, `data:` or `blob:` is blocked
  (pages, scripts, images, styles, fonts, `fetch`, XHR, WebSockets, beacons, preconnects), the page's
  Content-Security-Policy allows nothing else, it cannot navigate or open windows, and WebRTC is taken away.
- Read files: it gets only its own plugin's files. `files.open` shows a file to you in the Code tab; the page never
  sees what is in it. File pickers and dropped files are off.
- Keep anything: its storage goes when the panel closes.
- Run a program, except a line you were shown and agreed to, through `terminal.run`.

## This sample

To try it: Settings › Plugins › **Add Local Folder…**, choose this folder, and tick `tasks:read` and `tasks:write`.
Its tab is the last one of each project; its card is at the bottom of the Overview's right column. Untick
`tasks:write` under **Permissions…** to see the tab's Add button answer "Not allowed".
