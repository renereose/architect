# Settings

Everything you choose in Architect is a setting: a dotted key such as `terminal.fontSize`, a value, and a default. Each is declared once in `Sources/Architect/Core/Settings.swift`. The Settings window (⌘,), its search, the welcome wizard and the table below all come from those declarations. Back to the [README](../README.md).

## The Settings window

- A sidebar of sections (General, Appearance, Terminal, Editor, Keyboard, Agents, Notifications, Browser, Storage, Remote access, Plugins, Advanced) with a search field above it. A search finds settings in every section and lets you change them in the results.
- A changed setting has a dot and a Reset button. A value in the file that cannot be used is shown in red with the reason.
- The Terminal and Editor sections have live previews that follow the values as you change them.
- **Keyboard** lists every command with its shortcut. Click a row and press the new keys; Delete removes the shortcut, Escape cancels. A shortcut another command already has is only taken after asking. The shortcuts you change are saved in the `keys` setting.
- **Appearance** holds the theme gallery. New Theme copies the selected theme into one of your own, and its colors can be edited. Import reads a theme exported from Architect (JSON), an iTerm2 `.itermcolors` file or a Ghostty theme file; Export saves the selected theme as JSON.
- **Advanced** shows the data folder, opens `settings.json`, lists what in it could not be used, and has Reset All, which puts every setting back to its default and keeps your themes and projects.
- When a project is selected in the main window, a scope switch at the top of Settings chooses between your own values and "This project".

## Where settings live

| What | Where |
| --- | --- |
| Your settings, themes and the Claude Code choice | `~/Library/Application Support/Architect/settings.json` |
| A project's own values | `<project>/.architect/settings.json` |
| Defaults from plugins | the plugin's `settings.json`; see [PLUGINS.md](PLUGINS.md) |

`ARCHITECT_HOME` replaces the Architect folder, as in [DEVELOPMENT.md](DEVELOPMENT.md).

`settings.json` is a flat object of dotted keys. Besides the settings it holds `theme` (the id of the selected theme), `customThemes` and `connectClaude`, which are not settings and are not listed below.

```json
{
  "terminal.fontSize": 13,
  "editor.tabSize": 2,
  "keys": { "palette.open": "cmd+shift+o" }
}
```

- A value equal to the default is not written.
- A key Architect does not know is kept as it is.
- Edit the file by hand and save it: the change applies without a restart. A file that is not valid JSON leaves the last good values in use, and the next save from the app moves it aside as `settings.json.broken` rather than writing over it.
- A value that is wrong for its setting (text for a number, a number outside its range) is ignored, that setting keeps its default, and the rest of the file still applies. The reason shows in Settings under Advanced.
- Numbers are checked against the range in the table; a choice must be one of its listed values.

## Per-project overrides

A project can set its own values in `<project>/.architect/settings.json`, in the same form. For a setting, the order is: the project's value, then yours, then a plugin's default, then Architect's default. In Settings, choose "This project" to edit the project's file; a row the project sets is marked as overriding yours, and resetting it removes the key. The file is deleted when its last key goes. A project file that is not valid JSON is never written over; the project uses your settings until it is fixed.

The file is meant to be committed with the project, so put only what the team should share in it.

Reading a project's value is something each part of the app does for itself. These read the project's own value: the shell, its arguments and the environment of new terminals (`terminal.shell`, `terminal.shellArgs`, `terminal.env`), the editor settings (`editor.*`), and the browser (`browser.engine`). The other terminal settings and the rest are read from your own values only, whatever a project file says.

## Shortcuts

A shortcut is text such as `cmd+shift+p`: modifiers `cmd`, `shift`, `alt` (or `opt`), `ctrl`, joined with `+`, and one key (a character or a word such as `return`, `escape`, `space`, `tab`, `delete`, `up`, `down`, `left`, `right`, `f1` to `f12`). It needs `cmd`, `alt` or `ctrl`, or be a function key, so it never takes plain typing; the board's single-key actions are the exception. The `+` key itself cannot be written. The `keys` setting maps a command id to a shortcut; `""` removes the shortcut. Commands not listed keep their own. The command ids are in the source: `App/Commands.swift` (menu bar and tabs), `Code/CodeCommands.swift`, `Terminal/TerminalCommands.swift` and `Tasks/TaskKeys.swift`.

## All settings

### General

| Key | Type and values | Default | What it does |
| --- | --- | --- | --- |
| `general.startupTab` | one of: last, or a tab: overview, tasks, sessions, code, browser, runs, skills, decisions, runtime, architecture, disk | `last` | The tab a project opens on: the one used last, or always the same one. |
| `general.quitKeepsTerminals` | true or false | `true` | Their programs go on and are there again on the next start. Quit and Stop All Terminals always ends them; the next start then opens new shells in the same folders and panes. |
| `general.confirmCloseRunning` | true or false | `false` | Asks first when a program other than the shell is still running in it. |
| `general.checkForUpdates` | true or false | `true` | Asks GitHub for the latest release once a day. Nothing about you or your projects is sent. |
| `general.tabOrder` | list of text | `[]` | Tab ids in the order the bar shows them; tabs not listed follow in their own order. |
| `general.hiddenTabs` | list of text | `[]` | Tab ids left out of the bar. Their shortcuts and the overflow menu still open them. |

### Appearance

| Key | Type and values | Default | What it does |
| --- | --- | --- | --- |
| `appearance.density` | one of: compact, regular, roomy | `regular` | Compact fits more rows into the window with smaller margins and controls; roomy gives them more space. |
| `appearance.fontSizeOffset` | whole number -2 to 6 | `0` | Points added to all text outside the terminals and the editor. |
| `appearance.tabLabels` | one of: active, always, never | `always` | Which project tabs show their name beside the icon. Where there is no room for all, only the current one does. |
| `appearance.reduceMotion` | true or false | `false` | Panels, tabs and sheets change without animating. |

### Terminal

| Key | Type and values | Default | What it does |
| --- | --- | --- | --- |
| `terminal.fontFamily` | text | `empty` | Name of a monospaced font. Empty uses the system's (SF Mono). |
| `terminal.fontSize` | number 6 to 72 | `12` | In points. Asked in the welcome wizard. |
| `terminal.lineHeight` | number 0.8 to 3 | `1` | The height of a line, as a multiple of the font's own. |
| `terminal.cursorShape` | one of: block, bar, underline | `block` | A program in the terminal may choose another while it runs. |
| `terminal.cursorBlink` | true or false | `true` | The cursor blinks while the terminal has focus. |
| `terminal.scrollback` | whole number 0 to 100,000 | `500` | Lines kept above the screen to scroll back to. |
| `terminal.shell` | text | `empty` | The program a new terminal starts. Empty uses your login shell ($SHELL, else /bin/zsh). |
| `terminal.shellArgs` | list of text | `["-l"]` | Given to the shell. -l makes it a login shell, which reads your profile. |
| `terminal.env` | object of text | `{}` | Variables for new terminals, added to the app's own. |
| `terminal.bell` | one of: off, sound, visual | `sound` | What a program ringing the bell does. |
| `terminal.copyOnSelect` | true or false | `false` | Selected text goes to the clipboard at once. |
| `terminal.optionAsMeta` | true or false | `false` | Option sends Meta on every key, for shell key bindings like Option-B. Off, Option types the keyboard's special characters (@ is Option-2 on many layouts) and is Meta only on the keys that type none: Option-Left, Option-Backspace. |
| `terminal.padding` | whole number 0 to 40 | `10` | Space between the pane's edge and the text, in points. |
| `terminal.gpu` | true or false | `true` | Busy output costs far less processor time. Off draws on the processor. |
| `terminal.newPlacement` | one of: here, right, below | `here` | Where a new terminal goes: in the focused pane, or beside or below it. Asked in the welcome wizard. |

### Editor

| Key | Type and values | Default | What it does |
| --- | --- | --- | --- |
| `editor.fontFamily` | text | `empty` | A font name, or a CSS list of them. Empty uses the system's monospaced font. |
| `editor.fontSize` | number 6 to 72 | `12.5` | In points. Asked in the welcome wizard. |
| `editor.lineHeight` | number 0.8 to 3 | `1.6` | The height of a line, as a multiple of the font size. |
| `editor.ligatures` | true or false | `false` | Joins pairs like -> and != into one sign, in fonts that have them. |
| `editor.tabSize` | whole number 1 to 16 | `4` | Columns a tab takes. |
| `editor.insertSpaces` | true or false | `true` | The Tab key types spaces. |
| `editor.detectIndentation` | true or false | `true` | A file's own tabs or spaces, and their width, win over the two settings above. |
| `editor.wordWrap` | true or false | `false` | Option-Z turns it on and off in the editor. |
| `editor.minimap` | true or false | `true` | An outline of the whole file beside the scroll bar. |
| `editor.lineNumbers` | one of: on, relative, off | `on` | Relative counts lines from the cursor. |
| `editor.stickyScroll` | true or false | `true` | The lines that open the current function or block stay at the top while you scroll. |
| `editor.renderWhitespace` | one of: none, boundary, selection, trailing, all | `selection` | Where spaces and tabs are drawn as dots and arrows. |
| `editor.autosave` | one of: off, afterDelay, onFocusChange | `off` | When an edited file is saved without asking. |
| `editor.autosaveDelay` | whole number 100 to 60,000 | `1000` | Milliseconds after the last edit, when saving after a pause. |
| `editor.trimTrailingWhitespace` | true or false | `false` | Saving removes spaces and tabs at line ends. |
| `editor.insertFinalNewline` | true or false | `false` | Saving adds a line break at the end when there is none. |
| `editor.maxFileSizeMB` | whole number 1 to 200 | `2` | In megabytes. Bigger files are not opened in the editor. |
| `editor.hiddenFolders` | list of text | `[".git"]` | Folder names left out of the file tree and Quick Open. |

### Notifications

| Key | Type and values | Default | What it does |
| --- | --- | --- | --- |
| `notifications.claudeFinished` | true or false | `true` | A notice when Claude Code stops in one of your terminals while you look elsewhere. Asked in the welcome wizard. |
| `notifications.claudeNeedsInput` | true or false | `true` | A notice when Claude Code waits for an answer or a permission. Asked in the welcome wizard. |
| `notifications.sound` | true or false | `true` | Notices play the system sound. |

### Storage

| Key | Type and values | Default | What it does |
| --- | --- | --- | --- |
| `storage.scanFolders` | list of text | `[]` | Storage looks here for node_modules, target and the like, besides the folders your projects are in. |
| `storage.warnBelowGB` | whole number 0 to 500 | `10` | In gigabytes. 0 turns the warning off. |

### Browser

| Key | Type and values | Default | What it does |
| --- | --- | --- | --- |
| `browser.homePage` | text | `empty` | The address a new tab opens. Empty leaves it blank. |
| `browser.openConsole` | true or false | `true` | The console and network log start open beside the page. |
| `browser.engine` | text | `builtin` | What shows the Browser tab's pages: the built-in view, or a Chromium browser you have installed. Asked in the welcome wizard. |

### Keys

| Key | Type and values | Default | What it does |
| --- | --- | --- | --- |
| `keys` | object of text | `none` | Command id to shortcut, as "code.save": "cmd+s". Commands not listed keep their own. |
