# Plugins

A plugin is a Git repository, or a folder, with a `plugin.json` at its top. It can add themes, commands, file icons, editor languages, snippets, settings, shortcuts and **panels**: web pages shown as a project tab, an Overview card or a button in a terminal pane's header. Architect reads a plugin's files; it never runs code from one. The two things that can run are a command you allowed yourself, and a panel's page inside a locked-down web view. Back to the [README](../README.md).

Two working samples are in the repository. They hold the full format of every file:

- [plugins/example-plugin](../plugins/example-plugin/README.md): a theme, two commands, an icon, a language, snippets.
- [plugins/example-panel-plugin](../plugins/example-panel-plugin/README.md): a tab and an Overview card that use the bridge.

## What a plugin can add

| File | Adds |
| --- | --- |
| `plugin.json` | Required. Name, title, version, description, author, homepage, minimum app version, permissions and panels. |
| `themes/*.json` | Color themes, in the format of Architect's own themes. They show in Settings under the plugin's title and in the command palette as "Theme: name". |
| `commands.json` | Shell lines to run from the command palette or a shortcut. Needs the `terminal:run` permission and your approval of each line. |
| `icons.json` | File icons, by file name or extension, from SF Symbols. |
| `languages/*.json` | Syntax colors for a language in the editor (a Monarch tokenizer), by extension or file name. |
| `snippets/*.json` | Snippets for a language, in the shape VS Code uses. |
| `settings.json` | `defaults` for Architect's own settings, and `declare` for new settings of the plugin's own, which appear in Settings in a section named after the plugin. |
| `keys.json` | Default shortcuts for any command. |
| `panels` (in `plugin.json`) | Web pages, see [Panels](#panels). |

Every file but `plugin.json` is optional, and each is found by its name. A file that cannot be used is left out and the reason shows under the plugin in Settings › Plugins; the rest still works. Only a broken `plugin.json` leaves the whole plugin out. All files are UTF-8 JSON.

## Write a plugin

1. Make a folder with a `plugin.json`. Only `name` is required.

   ```json
   {
     "name": "my-plugin",
     "title": "My Plugin",
     "version": "1.0.0",
     "description": "What it adds, in a sentence or two.",
     "author": "You",
     "homepage": "https://example.com/my-plugin",
     "minAppVersion": "0.2.0",
     "permissions": []
   }
   ```

2. Add the files you want, using the samples as a guide.

### Manifest fields

| Key | Type | Meaning |
| --- | --- | --- |
| `name` | text, required | The plugin's id: 1 to 64 lowercase letters, digits and dashes, starting with a letter or digit. It names the installed folder and prefixes the plugin's command ids, theme ids and setting keys. |
| `title` | text | The name people see. Defaults to `name`. |
| `version` | text | Shown in Settings and when updating. |
| `description` | text | Shown in Settings and before installing. |
| `author` | text | Shown before installing. |
| `homepage` | text | Shown before installing. |
| `minAppVersion` | text | The oldest Architect that may load it, as `major.minor.patch`. An older one lists the plugin as needing a newer version and leaves it out. Not checked when Architect runs from source with `swift run`. |
| `permissions` | list of text | What the plugin asks to be allowed; see [Permissions](#permissions). |
| `panels` | list of objects | See [Panels](#panels). |

Any other key is kept and ignored, so a plugin written for a newer Architect still loads. A key with the wrong type makes the manifest invalid. Two plugins that are on cannot share a name: yours are read first, then each project's, and a later one with a taken name is left out with a note.

## Test it locally

1. Open Settings › Plugins and choose **Add Local Folder…**, then pick your folder. The folder is linked, not copied.
2. Edit your files, then press **Reload** (or run **Reload Plugins** from the command palette, ⇧⌘P) to see the change.
3. Problems show under the plugin in the list. **Show in Finder** opens its folder.

## Where plugins live and how they are trusted

| Kind | Folder | On when |
| --- | --- | --- |
| Yours | `~/Library/Application Support/Architect/plugins/<name>/` | Installed. Turn it off in Settings › Plugins. |
| A project's | `<project>/.architect/plugins/<name>/` | You trust it for that project in Settings › Plugins. |

A project's plugins travel with its repository, so everyone who clones it gets them. They stay off until each person trusts them on their own Mac; the trust prompt lists everything the plugin adds and every command line it could run. What you decided (trust, on and off, allowed commands, granted permissions) is kept in Architect's own data folder, in `plugins.json`, never in the project, so a repository cannot trust itself. A project's plugin shows its panels in that project only.

## Share it

1. Push the folder as a Git repository with `plugin.json` at the top. (A plugin can also live in a subfolder, which is how the index lists the samples.)
2. Others install it from **Settings › Plugins › Install from Git URL…** with an `https://`, `ssh://` or `git@host:path` address. Architect downloads the newest commit (`git clone --depth 1`, with Git hooks and the file-system monitor off), reads it and shows its title, version, description, what it adds, the permissions it asks for and every command line. Nothing is installed until you agree. A plugin whose name is already installed is refused unless you tick Replace.
3. To ship a plugin with a project instead, commit it to `<project>/.architect/plugins/<name>/`.
4. **Update** (for plugins installed from Git) fetches the newest commit and shows the new version, any permission that is new or gone, and the command lines before switching. A new permission is not granted until you tick it, and a changed command line is gone until you allow it again.
5. **Remove** moves the plugin's folder to the Trash; for a linked folder only the link goes. **Export My Setup as a Plugin…** writes a new plugin folder from your own themes, shortcuts and changed settings.

### The public index

**Browse…** in Settings › Plugins shows the public list, which is `plugins/index.json` in Architect's repository. It is fetched only when you open Browse, and installing from it goes through the same download and review as any Git address. To list a plugin, open a pull request that adds an entry:

```json
{
  "name": "my-plugin",
  "repository": "https://github.com/you/my-plugin.git",
  "path": "optional/folder/inside/the/repository",
  "description": "One line, up to 300 characters.",
  "tag": "theme"
}
```

`name` follows the rules above, `repository` must be an `https://` Git address, `path` is optional, and `tag` is a short lowercase label such as `example` or `theme`. An entry with a missing or unusable field is left out of the list, and the list may hold at most 500 entries and 512 KB.

## Permissions

You see every permission when you install, add, trust or update a plugin, each with a box. Only what you tick is granted, and **Permissions…** in Settings › Plugins changes it later. Taking a permission back works at once. A permission Architect does not know is shown as unknown and never granted.

| Permission | Lets the plugin |
| --- | --- |
| `terminal:run` | Have commands, once you allow each line, and, from a panel, ask you to run a line in a new terminal. |
| `tasks:read` | Panels read the project's tasks and hear when one changes. |
| `tasks:write` | Panels add tasks and change their status. |
| `files:read` | Panels open the project's files in the Code tab and hear when one is saved. |
| `network` | Panels load from and connect to http, https, ws and wss addresses. |

A plugin's commands run only when all of these hold: `plugin.json` lists `terminal:run`; you allowed the commands (when installing, trusting, or with the **Allow … Commands…** button, where every line is shown exactly as it will run); and the line is the one you allowed. **Disallow Commands** takes them all back. Without the permission, the plugin still gives its themes, icons, languages, snippets, settings and shortcuts.

Settings that choose a program to run (`terminal.shell`, `terminal.shellArgs`, `terminal.env`) cannot be given a default by a plugin.

## Panels

A panel is declared in `plugin.json`:

```json
"panels": [
  { "id": "tasks", "where": "tab", "title": "Task List", "icon": "list.bullet.rectangle", "page": "panels/tasks.html" },
  { "id": "count", "where": "overview", "title": "Open tasks", "icon": "number", "page": "panels/count.html", "height": 96 }
]
```

| Key | Meaning |
| --- | --- |
| `id` | Required. Lowercase letters, digits and dashes, unique in the plugin. |
| `where` | Required. `tab` (a tab of every project, after Architect's own), `overview` (a card in the Overview's right column) or `terminal` (a button in each terminal pane's header that opens the page in a popover). |
| `title` | Required, 1 to 40 characters. |
| `icon` | Required. An SF Symbol. |
| `page` | Required. A path to an `.html` file in the plugin's folder that exists. |
| `height` | 60 to 800 points, for a card or a popover. Defaults to 180. |

A panel that cannot be used leaves the whole `panels` list out, with the reason under the plugin.

The page is served from `architect-plugin://<plugin name>/<page>`, and relative links to files of the plugin work. It is a fresh page each time the panel is shown, with `localStorage`, cookies and caches gone when it closes; keep what must last in the project's tasks. The current theme is set as CSS variables on `<html>` (`--arch-bg`, `--arch-text`, `--arch-accent` and the rest of the theme's color names) and changes with it.

### The bridge

`window.architect` is there before the page's scripts run and cannot be replaced. Every call returns a promise; a call that is not allowed rejects with an error whose message says why.

| Call | Needs | Returns |
| --- | --- | --- |
| `architect.project()` | nothing | `{ name, folder, activeFolder, key, panel, where }` |
| `architect.theme()` | nothing | `{ dark, colors }` |
| `architect.permissions()` | nothing | The permissions granted. |
| `architect.tasks.list()` | `tasks:read` | `[{ id, title, status, priority, labels }]` for every task of the project. |
| `architect.tasks.add({ title, detail, status })` | `tasks:write` | The new task. `title` is required (up to 300 characters); `status` defaults to `inbox`. |
| `architect.tasks.setStatus(id, status)` | `tasks:write` | The task. Any status but `inbox`. |
| `architect.files.open(path, line)` | `files:read` | `true`. Opens a file of the project in the Code tab; the page never gets its contents. A path outside the project, also through a link, is refused. |
| `architect.terminal.run(line)` | `terminal:run` | `true` once it runs. Types one line into a new terminal. You are asked each time, with the exact line, unless you ticked "Always run this exact line" for it. A line with a line break or control character is refused. |
| `architect.on(event, fn)` | see below | A function that stops listening. |

Events: `taskChanged` (`tasks:read`: a task added or changed, or `{ id, removed: true }`), `fileSaved` (`files:read`: `{ path }`), `agentStopped` (nothing needed: a Claude session in the project finished its turn) and `theme` (nothing needed). An event the plugin may not hear is not sent. Changes a panel makes to tasks are recorded in their activity as `plugin · <title>`.

## On Windows

The Windows app reads the same plugins, with these differences:

- A command's line, and a line a panel runs, is typed into PowerShell, so a line for `zsh` may not work there.
- A plugin is installed from an `https://` address only. A repository that holds symbolic links or submodules, takes more than 3 minutes or is larger than 200 MB is refused. An update is downloaded and reviewed in full, and the version it replaces goes to the Recycle Bin.
- Each panel opens in a window of its own: from its tab, its card in the Overview, or the command palette ("Open Panel: title", also for `terminal` panels).
- File icons are left out, as they are SF Symbols. Of a Monarch tokenizer, embedded languages are not read.
- `minAppVersion` counts in the versions of the Mac app.

## The security model

- **No code runs when you install, update, trust, load or turn on a plugin.** Only a command line you allowed runs, when you pick it, and only as you saw it. A command runs as you, in the project's active folder (its chosen Git worktree, else the project folder), with your files and network; a line such as `./scripts/build.sh` runs whatever that script holds at the time.
- **A panel's page runs in a web view, not in Architect.** The web view has no stored data and cannot open windows, show alerts or file pickers, take downloads, or use the camera or microphone. It reaches Architect only through the bridge, and each call is checked against what you granted.
- **Without `network`, a panel has no network.** Every load that is not the plugin's own files, `data:` or `blob:` is blocked, the page's Content-Security-Policy allows nothing else, and WebRTC is removed.
- **A panel cannot read files.** It gets only its own plugin's files: nothing hidden, no `..`, and no file that is a link pointing out of the plugin's folder. A plugin cannot read any file outside its own folder.
- **A project cannot trust itself.** Trust and permissions live in your data folder.
- **A plugin cannot turn itself on in a project**, and cannot set your shell, its arguments or its environment.
- **The public index is untrusted.** Every field is checked and an entry that fails is left out. Installing from it shows the same review as any address.

Limits that remain, in plain words:

- The page is checked, then read by its resolved path. A link swapped in between those two steps would be read, but only something already able to write into the plugin's folder could do that.
- The block list that cuts off the network is fixed text. If it ever failed to compile, a panel would stay blank and a line would go to standard error.
- A command's output in the sheet keeps the last 200 KB, and a character split across two reads can show as two replacement marks.
- When a plugin is turned off its language colouring and snippets go at once, but the language's name stays known to the editor until Architect restarts.
