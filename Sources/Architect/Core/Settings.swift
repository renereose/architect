import Foundation

/// The app's own settings. Each default is what the app did before it had the setting.
extension Setting {
    /// In the order the Settings window shows them; its sections come in the order of their first setting here.
    static let builtIn: [Setting] = [
        .generalStartupTab, .generalQuitKeepsTerminals, .generalConfirmCloseRunning, .generalCheckForUpdates, .generalTabOrder, .generalHiddenTabs,
        .appearanceDensity, .appearanceFontSizeOffset, .appearanceTabLabels, .appearanceReduceMotion,
        .terminalFontFamily, .terminalFontSize, .terminalLineHeight, .terminalCursorShape, .terminalCursorBlink, .terminalScrollback,
        .terminalShell, .terminalShellArgs, .terminalEnv, .terminalBell, .terminalCopyOnSelect, .terminalOptionAsMeta,
        .terminalPadding, .terminalGPU, .terminalNewPlacement,
        .editorFontFamily, .editorFontSize, .editorLineHeight, .editorLigatures, .editorTabSize, .editorInsertSpaces,
        .editorDetectIndentation, .editorWordWrap, .editorMinimap, .editorLineNumbers, .editorStickyScroll, .editorRenderWhitespace,
        .editorAutosave, .editorAutosaveDelay, .editorTrimTrailingWhitespace, .editorInsertFinalNewline, .editorMaxFileSizeMB, .editorHiddenFolders,
        .notificationsClaudeFinished, .notificationsClaudeNeedsInput, .notificationsSound,
        .browserHomePage, .browserOpenConsole, .browserEngine,
        .storageScanFolders, .storageWarnBelowGB,
        .keys,
    ]

    // MARK: General

    static let generalStartupTab = choice("general.startupTab", "last", "Open a project on",
        "The tab a project opens on: the one used last, or always the same one.",
        options: ["last"] + ProjectTab.allCases.map { "\($0)" }, titles: ["Last used"] + ProjectTab.allCases.map(\.rawValue))
    static let generalQuitKeepsTerminals = bool("general.quitKeepsTerminals", true, "Keep terminals running after quitting",
        "Their programs go on and are there again on the next start. Quit and Stop All Terminals always ends them; the next start then opens new shells in the same folders and panes.")
    static let generalConfirmCloseRunning = bool("general.confirmCloseRunning", false, "Ask before ending a busy terminal",
        "Asks first when a program other than the shell is still running in it.")
    static let generalCheckForUpdates = bool("general.checkForUpdates", true, "Check for updates",
        "Asks GitHub for the latest release once a day. Nothing about you or your projects is sent.")

    /// Set from the tab bar's menus and Settings › General › Tabs, which edit them in place of generated rows.
    static let generalTabOrder = list("general.tabOrder", [], "Tab order",
        "Tab ids in the order the bar shows them; tabs not listed follow in their own order.")
    static let generalHiddenTabs = list("general.hiddenTabs", [], "Hidden tabs",
        "Tab ids left out of the bar. Their shortcuts and the overflow menu still open them.")

    // MARK: Appearance

    static let appearanceDensity = choice("appearance.density", "regular", "Density",
        "Compact fits more rows into the window with smaller margins and controls; roomy gives them more space.",
        options: ["compact", "regular", "roomy"])
    static let appearanceFontSizeOffset = int("appearance.fontSizeOffset", 0, "Text size",
        "Points added to all text outside the terminals and the editor.", in: -2...6)
    static let appearanceTabLabels = choice("appearance.tabLabels", "always", "Tab names",
        "Which project tabs show their name beside the icon. Where there is no room for all, only the current one does.",
        options: ["active", "always", "never"], titles: ["Current tab only", "Where there is room", "Never"])
    static let appearanceReduceMotion = bool("appearance.reduceMotion", false, "Reduce motion",
        "Panels, tabs and sheets change without animating.")

    // MARK: Terminal

    static let terminalFontFamily = string("terminal.fontFamily", "", "Font",
        "Name of a monospaced font. Empty uses the system's (SF Mono).")
    static let terminalFontSize = double("terminal.fontSize", 12, "Font size", "In points.", in: 6...72).askedOnFirstRun(10)
    static let terminalLineHeight = double("terminal.lineHeight", 1, "Line height",
        "The height of a line, as a multiple of the font's own.", in: 0.8...3)
    static let terminalCursorShape = choice("terminal.cursorShape", "block", "Cursor",
        "A program in the terminal may choose another while it runs.", options: ["block", "bar", "underline"])
    static let terminalCursorBlink = bool("terminal.cursorBlink", true, "Blinking cursor", "The cursor blinks while the terminal has focus.")
    static let terminalScrollback = int("terminal.scrollback", 500, "Scrollback",
        "Lines kept above the screen to scroll back to.", in: 0...100_000)
    static let terminalShell = string("terminal.shell", "", "Shell",
        "The program a new terminal starts. Empty uses your login shell ($SHELL, else /bin/zsh).")
    static let terminalShellArgs = list("terminal.shellArgs", ["-l"], "Shell arguments",
        "Given to the shell. -l makes it a login shell, which reads your profile.")
    static let terminalEnv = map("terminal.env", [:], "Environment",
        "Variables for new terminals, added to the app's own.")
    static let terminalBell = choice("terminal.bell", "sound", "Bell", "What a program ringing the bell does.",
        options: ["off", "sound", "visual"], titles: ["Nothing", "Sound", "Flash"])
    static let terminalCopyOnSelect = bool("terminal.copyOnSelect", false, "Copy on select", "Selected text goes to the clipboard at once.")
    static let terminalOptionAsMeta = bool("terminal.optionAsMeta", false, "Option as Meta",
        "Option sends Meta on every key, for shell key bindings like Option-B. Off, Option types the keyboard's special characters (@ is Option-2 on many layouts) and is Meta only on the keys that type none: Option-Left, Option-Backspace.")
    static let terminalPadding = int("terminal.padding", 10, "Padding",
        "Space between the pane's edge and the text, in points.", in: 0...40)
    static let terminalGPU = bool("terminal.gpu", true, "Draw with the GPU",
        "Busy output costs far less processor time. Off draws on the processor.")
    static let terminalNewPlacement = choice("terminal.newPlacement", "here", "New terminals open",
        "Where a new terminal goes: in the focused pane, or beside or below it.",
        options: ["here", "right", "below"], titles: ["In the focused pane", "To the right", "Below"]).askedOnFirstRun(11)

    // MARK: Editor

    static let editorFontFamily = string("editor.fontFamily", "", "Font",
        "A font name, or a CSS list of them. Empty uses the system's monospaced font.")
    static let editorFontSize = double("editor.fontSize", 12.5, "Font size", "In points.", in: 6...72).askedOnFirstRun(20)
    static let editorLineHeight = double("editor.lineHeight", 1.6, "Line height",
        "The height of a line, as a multiple of the font size.", in: 0.8...3)
    static let editorLigatures = bool("editor.ligatures", false, "Ligatures",
        "Joins pairs like -> and != into one sign, in fonts that have them.")
    static let editorTabSize = int("editor.tabSize", 4, "Tab size", "Columns a tab takes.", in: 1...16)
    static let editorInsertSpaces = bool("editor.insertSpaces", true, "Indent with spaces", "The Tab key types spaces.")
    static let editorDetectIndentation = bool("editor.detectIndentation", true, "Detect indentation",
        "A file's own tabs or spaces, and their width, win over the two settings above.")
    static let editorWordWrap = bool("editor.wordWrap", false, "Wrap long lines", "Option-Z turns it on and off in the editor.")
    static let editorMinimap = bool("editor.minimap", true, "Minimap", "An outline of the whole file beside the scroll bar.")
    static let editorLineNumbers = choice("editor.lineNumbers", "on", "Line numbers",
        "Relative counts lines from the cursor.", options: ["on", "relative", "off"])
    static let editorStickyScroll = bool("editor.stickyScroll", true, "Sticky scroll",
        "The lines that open the current function or block stay at the top while you scroll.")
    static let editorRenderWhitespace = choice("editor.renderWhitespace", "selection", "Show spaces and tabs",
        "Where spaces and tabs are drawn as dots and arrows.", options: ["none", "boundary", "selection", "trailing", "all"],
        titles: ["Nowhere", "Between words", "In the selection", "At line ends", "Everywhere"])
    static let editorAutosave = choice("editor.autosave", "off", "Save automatically", "When an edited file is saved without asking.",
        options: ["off", "afterDelay", "onFocusChange"], titles: ["Never", "After a pause in typing", "When the editor loses focus"])
    static let editorAutosaveDelay = int("editor.autosaveDelay", 1000, "Autosave pause",
        "Milliseconds after the last edit, when saving after a pause.", in: 100...60_000)
    static let editorTrimTrailingWhitespace = bool("editor.trimTrailingWhitespace", false, "Trim trailing spaces",
        "Saving removes spaces and tabs at line ends.")
    static let editorInsertFinalNewline = bool("editor.insertFinalNewline", false, "End with a newline",
        "Saving adds a line break at the end when there is none.")
    static let editorMaxFileSizeMB = int("editor.maxFileSizeMB", 2, "Largest file to open",
        "In megabytes. Bigger files are not opened in the editor.", in: 1...200)
    static let editorHiddenFolders = list("editor.hiddenFolders", [".git"], "Hidden folders",
        "Folder names left out of the file tree and Quick Open.")

    // MARK: Notifications

    static let notificationsClaudeFinished = bool("notifications.claudeFinished", true, "When Claude finishes",
        "A notice when Claude Code stops in one of your terminals while you look elsewhere.").askedOnFirstRun(30)
    static let notificationsClaudeNeedsInput = bool("notifications.claudeNeedsInput", true, "When Claude needs you",
        "A notice when Claude Code waits for an answer or a permission.").askedOnFirstRun(31)
    static let notificationsSound = bool("notifications.sound", true, "Sound", "Notices play the system sound.")

    // MARK: Storage

    static let storageScanFolders = list("storage.scanFolders", [], "Folders to search for build folders",
        "Storage looks in these folders for node_modules, target and the like in repositories that are not projects here.")
    static let storageWarnBelowGB = int("storage.warnBelowGB", 10, "Warn when free space is below",
        "In gigabytes. 0 turns the warning off.", in: 0...500)

    // MARK: Browser

    static let browserHomePage = string("browser.homePage", "", "Home page", "The address a new tab opens. Empty leaves it blank.")
    static let browserOpenConsole = bool("browser.openConsole", true, "Show the console",
        "The console and network log start open beside the page.")
    static let browserEngine = string("browser.engine", "builtin", "Browser",
        "What shows the Browser tab's pages: the built-in view, or a Chromium browser you have installed.").askedOnFirstRun(50)

    // MARK: Keys

    /// Read by the shortcut editor: only shortcuts the owner changed are in it.
    static let keys = map("keys", [:], "Keyboard shortcuts",
        "Command id to shortcut, as \"code.save\": \"cmd+s\". Commands not listed keep their own.")
}
