# Writing an Architect plugin

A plugin is a folder of plain files. Architect reads them; it never runs code from a plugin. The one exception is a
command you allow yourself: a shell line you have seen, which runs when you pick it (see [commands.json](#commandsjson)).

This folder is a working sample. It adds a theme, two commands, an icon for Makefiles, and colours and snippets for
`.env` files. Copy it to start your own.

```
example-plugin/
├── plugin.json            required: who the plugin is
├── themes/dusk.json       a colour theme
├── commands.json          shell lines you can run from the command palette
├── icons.json             file icons in the file tree, tabs and Quick Open
├── languages/dotenv.json  syntax colours for a language in the editor
├── snippets/dotenv.json   snippets for that language
└── README.md              this file (not read by Architect)
```

Every file except `plugin.json` is optional. Architect finds each one by its name; files with other names are
ignored. All files are UTF-8 JSON. A file that cannot be used is left out and the reason is shown under the plugin in
**Settings › Plugins**; the rest of the plugin still works. Only a broken `plugin.json` leaves the whole plugin out.

Contents: [Where plugins live](#where-plugins-live) · [Installing, updating, sharing](#installing-updating-and-sharing) ·
[plugin.json](#pluginjson) · [themes](#themesjson) · [commands.json](#commandsjson) · [icons.json](#iconsjson) ·
[languages](#languagesjson) · [snippets](#snippetsjson) · [settings.json](#settingsjson) · [keys.json](#keysjson) ·
[Shortcut text](#shortcut-text) · [Safety](#what-a-plugin-cannot-do)

## Where plugins live

| Kind | Folder | On when |
| --- | --- | --- |
| Yours | `~/Library/Application Support/Architect/plugins/<name>/` | Installed. Turn it off in Settings › Plugins. |
| A project's | `<project>/.architect/plugins/<name>/` | You trust it for that project in Settings › Plugins. |

A project's plugins travel with the project's repository, so everyone who clones it gets them. They stay off until each
person trusts them on their own Mac: the trust prompt shows everything the plugin adds and every command line it could
run. Trust, the on/off switches and allowed commands are kept in Architect's own data folder
(`~/Library/Application Support/Architect/plugins.json`), never in the project, so a repository cannot trust itself.

Two plugins that are on cannot share a name. Yours are read first, then each project's; a later one with a taken name
is left out, with a note.

## Installing, updating and sharing

All of this is in **Settings › Plugins**.

- **Install from Git URL…** takes an `https://`, `ssh://` or `git@host:path` address of a repository with `plugin.json`
  at its top. Architect downloads the newest commit (`git clone --depth 1`, with Git hooks off), reads it, and shows you
  its title, version, description, what it adds, what it asks for and every command line. Nothing is installed until
  you agree. A plugin whose name is already installed is refused unless you tick **Replace**.
- **Add Local Folder…** is for working on a plugin. The folder is linked, not copied: edit your files, then press
  **Reload** (or run **Reload Plugins** from the command palette, ⇧⌘P) to see the change.
- **Update** (for plugins installed from Git) fetches the newest commit and shows the new version, any permission that
  is new or gone, and the command lines, before switching to it. A permission that is new must be allowed again.
- **Remove** moves the plugin's folder to the Trash. For a linked folder only the link goes.
- **Export My Setup as a Plugin…** writes a new plugin folder with your own themes (`themes/`), your shortcuts
  (`keys.json`) and the settings you changed (`settings.json` defaults).

To share a plugin, push its folder as a Git repository, with `plugin.json` at the top. Others install it with the
repository's address. To ship it with a project instead, commit it to `<project>/.architect/plugins/<name>/`.

## plugin.json

Required. Only `name` must be there.

```json
{
  "name": "example-plugin",
  "title": "Example Plugin",
  "version": "1.0.0",
  "description": "A theme, two commands, an icon for Makefiles, and syntax colours and snippets for .env files.",
  "author": "Architect",
  "homepage": "https://github.com/renereose/architect/tree/main/plugins/example-plugin",
  "minAppVersion": "0.1.0",
  "permissions": ["terminal:run"]
}
```

| Key | Type | Meaning |
| --- | --- | --- |
| `name` | text, required | The plugin's id: 1 to 64 lowercase letters, digits and dashes, starting with a letter or digit (`my-plugin-2`). It names the installed folder and prefixes its commands, themes and settings. |
| `title` | text | The name people see. Defaults to `name`. |
| `version` | text | Shown in Settings and when updating. Any text; `1.2.3` reads best. |
| `description` | text | One or two sentences, shown in Settings and before installing. |
| `author` | text | Shown before installing. |
| `homepage` | text | Shown before installing. |
| `minAppVersion` | text | The oldest Architect that may load it, as `major.minor.patch`. An older Architect lists the plugin as needing a newer version and leaves it out. |
| `permissions` | list of text | What it asks to be allowed. Architect knows `terminal:run` (see [commands.json](#commandsjson)), and for panels `tasks:read`, `tasks:write`, `files:read` and `network` (see [example-panel-plugin](../example-panel-plugin/README.md)). Each is granted only when you tick it. Any other is shown as unknown and never granted. |
| `panels` | list of objects | Web pages shown as a project tab, an Overview card or a terminal pane's button. See [example-panel-plugin](../example-panel-plugin/README.md). |

Any other key is kept and ignored, so a plugin written for a newer Architect still loads. A key above with the wrong
type (a number for `title`, text for `permissions`) makes the manifest invalid.

## themes/*.json

One colour theme per file, in the same format as the themes in Architect's own `settings.json`.

```json
{
  "id": "dusk",
  "name": "Example Dusk",
  "dark": true,
  "colors": {
    "window": "#15131C", "bg": "#1B1924", "card": "#24212F", "inset": "#17151F",
    "line": "#302C3D", "selected": "#37324A", "focus": "#5C5478",
    "primary": "#EEEAF6", "text": "#D4CFE2", "secondary": "#9A93AE",
    "accent": "#F2A65A", "green": "#8FD694", "blue": "#7AB8F5", "error": "#F2777A",
    "purple": "#C49BF2", "yellow": "#EFD27A", "teal": "#6FCFC4", "orange": "#F59767",
    "selection": "#3D3656", "comment": "#7D7690", "keyword": "#F07FA8", "string": "#A8DBA0",
    "number": "#C49BF2", "type": "#7AB8F5", "tag": "#F2A65A", "attribute": "#6FCFC4"
  }
}
```

- `id` (text), `name` (text), `dark` (true or false) and `colors` (an object) are all required.
- Architect knows the theme as `<plugin name>.<id>`, here `example-plugin.dusk`, so ids only need to be unique within
  your plugin.
- `dark` sets the look of menus, system controls and web pages, and which built-in theme fills in missing colours.
- Each colour is `"#RRGGBB"`, exactly seven characters. A missing colour comes from Architect Dark or Architect Light;
  an unknown name or a value in another form is skipped.
- The theme shows in Settings › Themes under the plugin's title, and in the command palette as "Theme: Example Dusk".
  It cannot be edited there; make a new theme from it to change its colours.

The colour names, and where each is used:

| Group | Names |
| --- | --- |
| Surfaces | `window` (behind the panels), `bg` (panels, terminal, code), `card`, `inset` (text fields), `line` (borders), `selected` (selected rows), `focus` (focused border) |
| Text | `primary` (titles), `text` (body, terminal, code), `secondary` (small text) |
| Accent and status, also the terminal's colours | `accent`, `error` (red), `orange`, `yellow`, `green`, `teal`, `blue`, `purple` |
| Code | `keyword`, `string`, `number`, `type`, `tag` (tags and JSON keys), `attribute`, `comment` (also line numbers), `selection` |

## commands.json

A list of shell lines to run from the command palette (⇧⌘P) or a shortcut.

```json
[
  {
    "id": "recent-commits",
    "title": "Example: Show Recent Commits",
    "run": "git log --oneline --graph --decorate -20",
    "where": "terminal",
    "keys": "ctrl+alt+l"
  },
  {
    "id": "status",
    "title": "Example: Git Status",
    "run": "git status --short --branch",
    "where": "background"
  }
]
```

| Key | Type | Meaning |
| --- | --- | --- |
| `id` | text, required | Letters, digits, `.`, `-` and `_`, unique in the file. The command's full id is `<plugin name>.<id>`, here `example-plugin.recent-commits`. |
| `title` | text | The name in the palette. Defaults to `id`. |
| `run` | text, required | One line of shell (zsh). No line breaks; join steps with `&&` or `;`. |
| `where` | text | `"terminal"` (the default): a new terminal in the project, in the focused pane's place, with the line typed into it. `"split"`: the same, in a new pane to the right. `"background"`: run with `/bin/zsh -lc` in the project's folder; its output (standard output and errors together) shows in a sheet. Closing the sheet stops it if it is still running. |
| `keys` | text | A default shortcut, in [shortcut text](#shortcut-text). People can change it in Settings. |

Commands exist only when all of these hold:

1. `plugin.json` lists `"terminal:run"` in `permissions`;
2. you allowed it, when installing, trusting or later with **Allow Commands…** in Settings › Plugins, where every line
   is shown exactly as it will run;
3. the line is the one you allowed. If an update or an edit changes a line, that command is gone until you allow it
   again. **Disallow Commands** takes them all back.

Without the permission the plugin still gives its themes, icons, languages, snippets, settings and shortcuts.

A command of one of your plugins runs in the project open in the window; a command of a project's plugin runs in that
project. The folder is the project's active folder: the Git worktree chosen for it, else the project folder itself.
The line runs as you, with your files and your network, so in a shared plugin keep it plain and readable. Note that a
line like `./scripts/build.sh` runs whatever that script holds at the time, which you did not see when you allowed it.

## icons.json

File icons in the file tree, the editor's tabs, Quick Open and search results.

```json
{
  "makefile": { "symbol": "hammer", "color": "orange" },
  "env": { "symbol": "key.fill", "color": "#E5C76B" }
}
```

- Each key is compared with the whole file name first, then with its extension (the part after the last dot), both
  ignoring case. `"makefile"` matches a file named `Makefile`; `"env"` matches `prod.env`. A file named `.env` has no
  extension: to match it, use the key `".env"`.
- `symbol` (required) is the name of an SF Symbol, as in Apple's SF Symbols app.
- `color` is a [theme colour name](#themesjson) such as `"green"` or `"secondary"`, which follows the theme, or a fixed
  `"#RRGGBB"`. Defaults to `"secondary"`.
- A plugin's icon wins over Architect's own. When two plugins map the same key, the one read first wins.

## languages/*.json

Syntax colours for a language in the code editor, which is [Monaco](https://microsoft.github.io/monaco-editor/). One
language per file.

```json
{
  "id": "dotenv",
  "extensions": [".env"],
  "filenames": [".env", ".env.local", ".env.example", ".env.development", ".env.production", ".env.test"],
  "aliases": ["Dotenv", "env"],
  "configuration": {
    "comments": { "lineComment": "#" },
    "brackets": [["{", "}"]],
    "autoClosingPairs": [
      { "open": "\"", "close": "\"" },
      { "open": "'", "close": "'" },
      { "open": "{", "close": "}" }
    ],
    "surroundingPairs": [
      { "open": "\"", "close": "\"" },
      { "open": "'", "close": "'" }
    ]
  },
  "monarch": {
    "tokenizer": {
      "root": [
        ["^\\s*#.*$", "comment"],
        ["^(\\s*)(export)(\\s+)", ["", "keyword", ""]],
        ["^\\s*[A-Za-z_][A-Za-z0-9_.-]*", "attribute.name"],
        ["[A-Za-z_][A-Za-z0-9_.-]*(?=\\s*=)", "attribute.name"],
        ["=", "delimiter"],
        ["\\s+#.*$", "comment"],
        ["\"([^\"\\\\]|\\\\.)*\"", "string"],
        ["'[^']*'", "string"],
        ["\\$\\{[^}]*\\}|\\$[A-Za-z_][A-Za-z0-9_]*", "tag"],
        ["-?\\d+(\\.\\d+)?(?=\\s*(#|$))", "number"],
        ["(true|false)(?=\\s*(#|$))", "keyword"],
        ["[^\\s#\"'$]+", "string"],
        ["\\s+", ""]
      ]
    }
  }
}
```

| Key | Type | Meaning |
| --- | --- | --- |
| `id` | text, required | The language's id: letters, digits, `.`, `+`, `-` and `_`. Snippets refer to it. Using the id of a language the editor already has (`"ini"`) replaces its colouring. |
| `extensions` | list of text | File endings, with the dot: `[".env"]`. A file whose name ends in one gets the language. |
| `filenames` | list of text | Exact file names: `[".env.local"]`. |
| `aliases` | list of text | Other names for the language. The status bar shows its `id`. |
| `configuration` | object | Monaco's language configuration: `comments` (`lineComment` and/or `blockComment` as `["/*", "*/"]`), `brackets` (pairs), `autoClosingPairs` and `surroundingPairs` (`{"open", "close"}`). `wordPattern`, and the four patterns of `indentationRules` (`increaseIndentPattern`, `decreaseIndentPattern`, `indentNextLinePattern`, `unIndentedLinePattern`), may be given as regular-expression text. Other keys that need regular expressions or functions are not supported. |
| `monarch` | object | A [Monarch](https://microsoft.github.io/monaco-editor/monarch.html) tokenizer, with a `tokenizer` object that has at least `root`. |

Writing Monarch in JSON:

- A regular expression is a string instead of `/…/`. JSON needs every backslash doubled: the expression `\s+#.*$` is
  written `"\\s+#.*$"`, and a literal quote inside one is `\"`.
- A rule is `[regex, token]`, `[regex, token, next state]` such as `"@string"` or `"@pop"`, or
  `[regex, [token, token, …]]` with one token per group when the whole regex is made of groups. `{ "include": "@other" }`
  pulls in another state's rules. Other Monarch keys, like `ignoreCase`, `defaultToken`, `brackets`, and lists such as
  `"keywords": [...]` used through `"cases"`, work as in Monarch's documentation.
- A regex that starts with `^` only matches at the start of a line.
- These token names take their colour from the theme: `comment`, `keyword`, `string`, `number`, `regexp`, `type`,
  `tag`, `attribute.name` and `attribute.value`. Anything after a dot is free (`keyword.control`), and any other name
  shows in the normal text colour.
- The editor offers suggestions while you type, but not inside tokens named `string…` or `comment…`. Give the start of
  a line a non-string token if your snippets should pop up there, as the sample does.

When the plugin is turned off its colouring and snippets go at once. The language's name stays known to the editor
until Architect restarts; its files then show as plain text.

## snippets/*.json

Snippets for one language, in the shape VS Code uses. The file name is the language id: `snippets/dotenv.json` is for
`dotenv`, `snippets/python.json` would be for Python. Any language the editor knows works, not only a plugin's own.

```json
{
  "Variable": {
    "prefix": "var",
    "body": ["${1:NAME}=${2:value}"],
    "description": "A variable and its value"
  },
  "Exported variable": {
    "prefix": ["export", "exp"],
    "body": "export ${1:NAME}=${2:value}",
    "description": "A variable that child processes see, for shells that source the file"
  }
}
```

- Each key is the snippet's name, shown beside it in the suggestion list.
- `prefix` (required) is what you type to be offered it: text, or a list of text for several.
- `body` (required) is what is inserted: text, or a list of lines that are joined with line breaks. `$1`, `$2` are tab
  stops, `${1:NAME}` a tab stop with a placeholder, `$0` where the cursor ends. Write `\\$` in JSON for a literal `$`.
- `description` is shown with the suggestion.
- The snippets show in the suggestion list as you type, or with ⌃Space.

## settings.json

Defaults for Architect's settings, and new settings of the plugin's own.

```json
{
  "defaults": {
    "editor.tabSize": 2,
    "editor.wordWrap": true,
    "appearance.density": "compact"
  },
  "declare": [
    {
      "key": "example-plugin.greeting",
      "kind": "string",
      "default": "Hello",
      "title": "Greeting",
      "description": "What the example says first."
    },
    {
      "key": "example-plugin.count",
      "kind": "int",
      "default": 3,
      "range": [1, 10],
      "title": "How many",
      "description": "A whole number from 1 to 10."
    },
    {
      "key": "example-plugin.mood",
      "kind": "choice",
      "default": "calm",
      "options": ["calm", "busy"],
      "title": "Mood",
      "description": "One of two."
    }
  ]
}
```

`defaults` maps a setting's key to a value. It is the lowest layer above Architect's own defaults: a value you set
yourself always wins, and a project's own `.architect/settings.json` wins over both. When two plugins set the same key,
the one read first wins. A value the setting does not take, or a key no setting has, is ignored and noted in Settings ›
Plugins. Settings that choose a program to run (`terminal.shell`, `terminal.shellArgs`, `terminal.env`) cannot be set
by a plugin. The keys and their values are the ones in Architect's `settings.json`; Settings lists them all.

`declare` adds settings, shown in Settings in a section named after the plugin. Each has:

| Key | Meaning |
| --- | --- |
| `key` | Required. Must start with the plugin's name and a dot: `example-plugin.greeting`. |
| `kind` | Required. `bool`, `int`, `double`, `string`, `choice`, `list` (a list of text) or `map` (an object of text values). |
| `default` | Required. A value of that kind; for `int` and `double` inside `range`, for `choice` one of `options`. |
| `title` | The name shown. Defaults to the key. |
| `description` | One line shown under the title. |
| `range` | `int` and `double` only: `[lowest, highest]`. |
| `options` | `choice` only, required: the values to choose from. |

When the plugin is turned off its declared settings go from Settings; what you set for them stays in your
`settings.json`, for when it comes back.

## keys.json

Default shortcuts for any command: Architect's, this plugin's or another plugin's. They sit below your own: a shortcut
you set in Settings always wins.

```json
{
  "example-plugin.status": "ctrl+alt+g",
  "terminal.splitRight": "alt+cmd+d",
  "view.toggleSidebar": ""
}
```

- Each key is a command id; each value is [shortcut text](#shortcut-text), or `""` for no shortcut.
- Command ids: a plugin's command is `<plugin name>.<id>`; a theme's is `theme.<theme id>` (a plugin's theme:
  `theme.<plugin name>.<id>`). Architect's own include `file.new`, `window.new`, `terminal.new`, `terminal.splitRight`,
  `terminal.splitDown`, `file.goTo`, `palette.open`, `window.close`, `file.save`, `app.welcome`, `app.quitAll`,
  `view.toggleSidebar`, `plugins.reload`, and `tab.overview`, `tab.tasks`, `tab.sessions` and so on for each tab.
- When two plugins set the same command, the one read first wins.

## Shortcut text

Modifiers and one key, joined by `+`: `"ctrl+alt+l"`, `"shift+cmd+k"`. Upper and lower case are the same.

- Modifiers: `cmd` (or `command`), `shift`, `alt` (or `opt`, `option`), `ctrl` (or `control`), each at most once, in
  any order.
- The key is one character: a letter, a digit, or a sign such as `,` or `/`. The `+` key itself cannot be written.
- At least one of `cmd`, `alt` or `ctrl` is needed, so a shortcut never takes plain typing.

## What a plugin cannot do

- Run anything when it is installed, updated, trusted, loaded or turned on. Only a command you allowed runs, when you
  pick it, and only its line as you saw it. A panel's page runs JavaScript, but in a shut-in web view, never in
  Architect itself (see [example-panel-plugin](../example-panel-plugin/README.md#what-a-panel-cannot-do)).
- Read files outside its own folder. A file that is a link pointing out of the plugin is left out.
- Set the shell, its arguments or the terminal's environment.
- Turn itself on in a project: trust is kept on your Mac, not in the repository.

## This sample

| File | What it adds |
| --- | --- |
| `plugin.json` | The name `example-plugin` and the `terminal:run` permission for its two commands. |
| `themes/dusk.json` | "Example Dusk", a dark purple theme. |
| `commands.json` | "Example: Show Recent Commits" in a new terminal (⌃⌥L), and "Example: Git Status" in the background. |
| `icons.json` | A hammer for Makefiles. |
| `languages/dotenv.json` | Colours for `.env` files: comments, `export`, names, values, `${VARIABLES}`, numbers and true/false. |
| `snippets/dotenv.json` | `var` and `export` snippets for `.env` files. |

To try it: Settings › Plugins › **Add Local Folder…**, choose this folder, and allow its two commands if you like.
