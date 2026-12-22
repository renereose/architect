/**
 * The settings that make sense on Windows, with the keys, defaults and words of the Mac app's Core/Settings.swift, in
 * the order the Settings window shows them. No DOM in here: scripts/test.mjs runs it in Node.
 */
export interface Setting {
  key: string;
  kind: "bool" | "int" | "double" | "string" | "choice" | "list" | "map";
  fallback: boolean | number | string | string[] | Record<string, string>;
  title: string;
  help: string;
  options?: string[];
  titles?: string[];
  range?: [number, number];
}

type Kind = Setting["kind"];
const make = (kind: Kind) => (key: string, fallback: Setting["fallback"], title: string, help: string, more: Partial<Setting> = {}): Setting =>
  ({ key, kind, fallback, title, help, ...more });
const bool = make("bool"), string = make("string"), list = make("list"), map = make("map");
const int = (key: string, fallback: number, title: string, help: string, range: [number, number]) => make("int")(key, fallback, title, help, { range });
const double = (key: string, fallback: number, title: string, help: string, range: [number, number]) => make("double")(key, fallback, title, help, { range });
/** "afterDelay" as "After delay". */
const words = (id: string) => id.replace(/[A-Z]/g, (c) => ` ${c.toLowerCase()}`).replace(/^./, (c) => c.toUpperCase());
const choice = (key: string, fallback: string, title: string, help: string, options: string[], titles = options.map(words)) =>
  make("choice")(key, fallback, title, help, { options, titles });

/** The ids of the tabs in command ids and `general.startupTab`, in the order of app.ts's tabNames. */
export const tabIds = ["overview", "tasks", "sessions", "code", "browser", "runs", "skills", "decisions", "runtime", "architecture", "disk"];
const tabTitles = ["Overview", "Tasks", "Sessions", "Code", "Browser", "Agent runs", "Skills & agents", "Decisions", "Runtime", "Architecture", "Disk"];

export const settingsList: Setting[] = [
  choice("general.startupTab", "last", "Open a project on", "The tab a project opens on: the one used last, or always the same one.",
    ["last", ...tabIds], ["Last used", ...tabTitles]),
  bool("general.quitKeepsTerminals", true, "Keep terminals running after quitting",
    "Their programs go on and are there again on the next start. Quit and Stop All Terminals always ends them."),
  bool("general.confirmCloseRunning", false, "Ask before closing a terminal", "What runs in it is stopped when it closes."),
  bool("general.checkForUpdates", true, "Check for updates", "Asks GitHub for the latest release once a day. Nothing about you or your projects is sent."),
  list("general.tabOrder", [], "Tab order", "Tab ids in the order the bar shows them; tabs not listed follow in their own order."),
  list("general.hiddenTabs", [], "Hidden tabs", "Tab ids left out of the bar. Their shortcuts and the overflow menu still open them."),

  choice("appearance.density", "regular", "Density", "Compact fits more rows into the window with smaller margins and controls; roomy gives them more space.",
    ["compact", "regular", "roomy"]),
  int("appearance.fontSizeOffset", 0, "Text size", "Points added to all text outside the terminals and the editor.", [-2, 6]),
  choice("appearance.tabLabels", "always", "Tab names", "Which project tabs show their name beside the icon. Where there is no room for all, only the current one does.",
    ["active", "always", "never"], ["Current tab only", "Where there is room", "Never"]),
  bool("appearance.reduceMotion", false, "Reduce motion", "Panels, tabs and sheets change without animating."),

  string("terminal.fontFamily", "", "Font", "Name of a monospaced font. Empty uses Cascadia Mono, or Consolas."),
  double("terminal.fontSize", 12, "Font size", "In points.", [6, 72]),
  double("terminal.lineHeight", 1, "Line height", "The height of a line, as a multiple of the font's own.", [0.8, 3]),
  choice("terminal.cursorShape", "block", "Cursor", "A program in the terminal may choose another while it runs.", ["block", "bar", "underline"]),
  bool("terminal.cursorBlink", true, "Blinking cursor", "The cursor blinks while the terminal has focus."),
  int("terminal.scrollback", 500, "Scrollback", "Lines kept above the screen to scroll back to.", [0, 100000]),
  string("terminal.shell", "", "Shell", "The program a new terminal starts. Empty uses PowerShell (pwsh, else Windows PowerShell)."),
  list("terminal.shellArgs", [], "Shell arguments", "Given to the shell, besides what Architect needs."),
  map("terminal.env", {}, "Environment", "Variables for new terminals, added to the app's own."),
  choice("terminal.bell", "sound", "Bell", "What a program ringing the bell does.", ["off", "sound", "visual"], ["Nothing", "Sound", "Flash"]),
  bool("terminal.copyOnSelect", false, "Copy on select", "Selected text goes to the clipboard at once."),
  int("terminal.padding", 10, "Padding", "Space between the pane's edge and the text, in points.", [0, 40]),
  choice("terminal.newPlacement", "here", "New terminals open", "Where a new terminal goes: in the focused pane, or beside or below it.",
    ["here", "right", "below"], ["In the focused pane", "To the right", "Below"]),

  string("editor.fontFamily", "", "Font", "A font name, or a CSS list of them. Empty uses the system's monospaced font."),
  double("editor.fontSize", 12.5, "Font size", "In points.", [6, 72]),
  double("editor.lineHeight", 1.6, "Line height", "The height of a line, as a multiple of the font size.", [0.8, 3]),
  bool("editor.ligatures", false, "Ligatures", "Joins pairs like -> and != into one sign, in fonts that have them."),
  int("editor.tabSize", 4, "Tab size", "Columns a tab takes.", [1, 16]),
  bool("editor.insertSpaces", true, "Indent with spaces", "The Tab key types spaces."),
  bool("editor.detectIndentation", true, "Detect indentation", "A file's own tabs or spaces, and their width, win over the two settings above."),
  bool("editor.wordWrap", false, "Wrap long lines", "Alt+Z turns it on and off in the editor."),
  bool("editor.minimap", true, "Minimap", "An outline of the whole file beside the scroll bar."),
  choice("editor.lineNumbers", "on", "Line numbers", "Relative counts lines from the cursor.", ["on", "relative", "off"]),
  bool("editor.stickyScroll", true, "Sticky scroll", "The lines that open the current function or block stay at the top while you scroll."),
  choice("editor.renderWhitespace", "selection", "Show spaces and tabs", "Where spaces and tabs are drawn as dots and arrows.",
    ["none", "boundary", "selection", "trailing", "all"], ["Nowhere", "Between words", "In the selection", "At line ends", "Everywhere"]),
  choice("editor.autosave", "off", "Save automatically", "When an edited file is saved without asking.",
    ["off", "afterDelay", "onFocusChange"], ["Never", "After a pause in typing", "When the editor loses focus"]),
  int("editor.autosaveDelay", 1000, "Autosave pause", "Milliseconds after the last edit, when saving after a pause.", [100, 60000]),
  bool("editor.trimTrailingWhitespace", false, "Trim trailing spaces", "Saving removes spaces and tabs at line ends."),
  bool("editor.insertFinalNewline", false, "End with a newline", "Saving adds a line break at the end when there is none."),
  int("editor.maxFileSizeMB", 2, "Largest file to open", "In megabytes. Bigger files are not opened in the editor.", [1, 200]),
  list("editor.hiddenFolders", [".git"], "Hidden folders", "Folder names left out of the file tree and Quick Open."),

  bool("notifications.claudeFinished", true, "When Claude finishes", "A notice when Claude Code stops in one of your terminals while you look elsewhere."),
  bool("notifications.claudeNeedsInput", true, "When Claude needs you", "A notice when Claude Code waits for an answer or a permission."),
  bool("notifications.sound", true, "Sound", "Notices play the system sound."),

  string("browser.homePage", "", "Home page", "The address a new tab opens. Empty leaves it blank."),

  list("storage.scanFolders", [], "Folders to search for build folders", "Storage looks here for node_modules, target and the like, besides the folders your projects are in."),
  int("storage.warnBelowGB", 10, "Warn when free space is below", "In gigabytes. 0 turns the warning off.", [0, 500]),

  map("keys", {}, "Keyboard shortcuts", 'Command id to shortcut, as "code.save": "ctrl+s". Commands not listed keep their own.'),
];

/** Why a value from the file does not fit its setting; null when it does. */
export function check(s: Setting, value: unknown): string | null {
  const text = (v: unknown) => typeof v === "string";
  const inRange = (n: number) => !s.range || (n >= s.range[0] && n <= s.range[1]);
  const bounds = () => `must be from ${s.range![0]} to ${s.range![1]}`;
  switch (s.kind) {
    case "bool": return typeof value === "boolean" ? null : "must be true or false";
    case "int": return !Number.isInteger(value) ? "must be a whole number" : inRange(value as number) ? null : bounds();
    case "double": return !Number.isFinite(value) ? "must be a number" : inRange(value as number) ? null : bounds();
    case "string": return text(value) ? null : "must be text";
    case "choice": return s.options!.includes(value as string) ? null : `must be one of ${s.options!.map((o) => `"${o}"`).join(", ")}`;
    case "list": return Array.isArray(value) && value.every(text) ? null : "must be a list of text";
    case "map": return value !== null && typeof value === "object" && !Array.isArray(value) && Object.values(value).every(text) ? null : "must be an object of text values";
  }
}
