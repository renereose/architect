import AppKit
import SwiftUI

extension Check {
    static func settingsWindow(_ home: String) -> String? {
        settingRows(home) ?? settingsSearch() ?? MainActor.assumeIsolated { shortcutRules() ?? shortcutRoundTrip(home) ?? menuPatch() }
            ?? themeFiles() ?? welcomeSteps(home)
    }

    /// Which control each kind gets; changed and reset in the owner's scope; a project's override.
    private static func settingRows(_ home: String) -> String? {
        let kinds: [(Setting, SettingRowModel.Control)] = [(.editorMinimap, .toggle), (.terminalFontSize, .stepper), (.editorTabSize, .stepper),
            (.terminalShell, .field), (.terminalCursorShape, .menu), (.terminalShellArgs, .list), (.terminalEnv, .map)]
        for (s, want) in kinds where SettingRowModel.control(for: s.kind) != want { return "\(s.key) gets \(SettingRowModel.control(for: s.kind))" }
        let prefs = Preferences(file: URL(fileURLWithPath: home + "/rows-settings.json")), proj = home + "/rows-project"
        var row = SettingRowModel(.terminalFontSize, prefs: prefs)
        guard !row.changed, row.value == .double(12), row.problem == nil, !row.overrides else { return "a default row looks changed" }
        guard row.set(.double(14), prefs) == nil else { return "set" }
        row = SettingRowModel(.terminalFontSize, prefs: prefs)
        guard row.changed, row.value == .double(14), !row.overrides else { return "a changed row is not marked" }
        row.reset(prefs)
        guard !SettingRowModel(.terminalFontSize, prefs: prefs).changed, prefs[.terminalFontSize] == 12 else { return "reset" }
        // a project: its own value wins and is marked; reset there gives the owner's value back
        prefs[.editorTabSize] = 2
        var inProject = SettingRowModel(.editorTabSize, prefs: prefs, project: proj)
        guard !inProject.overrides, inProject.value == .int(2) else { return "a project row without an override" }
        inProject.set(.int(8), prefs)
        inProject = SettingRowModel(.editorTabSize, prefs: prefs, project: proj)
        let user = SettingRowModel(.editorTabSize, prefs: prefs)
        guard inProject.overrides, inProject.changed, inProject.value == .int(8), user.value == .int(2), !user.overrides else { return "override not detected" }
        guard !SettingRowModel(.editorMinimap, prefs: prefs, project: proj).overrides else { return "an untouched row overrides" }
        inProject.reset(prefs)
        guard !SettingRowModel(.editorTabSize, prefs: prefs, project: proj).overrides, prefs[.editorTabSize, project: proj] == 2 else { return "reset of an override" }
        // a bad value in the file shows its reason, and reset removes it
        try? Data(#"{"editor.tabSize":99}"#.utf8).write(to: URL(fileURLWithPath: home + "/rows-settings.json"))
        prefs.reload()
        let bad = SettingRowModel(.editorTabSize, prefs: prefs)
        guard bad.problem == "must be from 1 to 16", bad.changed, bad.value == .int(4) else { return "problem: \(bad.problem ?? "none")" }
        bad.reset(prefs)
        guard prefs.problems.isEmpty else { return "reset kept a bad value" }
        // reset all keeps themes
        prefs.select(.nord); prefs.duplicate(); prefs[.terminalPadding] = 3; prefs[.keys] = ["file.save": "alt+cmd+s"]
        let mine = prefs.current.id
        MainActor.assumeIsolated { AdvancedPane.resetAll(prefs) }
        guard prefs[.terminalPadding] == 10, prefs[.keys].isEmpty, prefs.current.id == mine, prefs.custom.count == 1 else { return "reset all" }
        return nil
    }

    /// By title, description and key, across sections, in window order; panes by keywords; run-time sections show.
    private static func settingsSearch() -> String? {
        let prefs = Preferences(file: URL(fileURLWithPath: NSTemporaryDirectory() + "unused-\(UUID()).json"))
        let panes = [SettingsPane(id: "t.themes", section: "appearance", title: "Themes", icon: "x", keywords: "palette itermcolors") { EmptyView() },
                     SettingsPane(id: "t.preview", section: "terminal", title: "Preview", icon: "x", pinned: true) { EmptyView() }]
        var sections = SettingsSection.all(declared: prefs.sections, panes: panes.map(\.section))
        guard sections.map(\.id) == SettingsSection.fixed.map(\.id) else { return "sections: \(sections.map(\.id))" }
        func find(_ q: String) -> [String: [String]] {
            Dictionary(uniqueKeysWithValues: SettingsSearch.results(q, sections: sections, declarations: prefs.declarations, panes: panes, hidden: ["keys"])
                .map { ($0.id, $0.settings.map(\.key) + $0.panes.map(\.id)) })
        }
        let order = SettingsSearch.results("font size", sections: sections, declarations: prefs.declarations, panes: panes, hidden: []).map(\.id)
        // "font size" is in a title, a key (appearance.fontSizeOffset) and a description (editor.lineHeight)
        guard order == ["appearance", "terminal", "editor"], find("font size") == ["appearance": ["appearance.fontSizeOffset"], "terminal": ["terminal.fontSize"],
              "editor": ["editor.fontSize", "editor.lineHeight"]] else { return "font size: \(find("font size"))" }
        guard find("cursorshape") == ["terminal": ["terminal.cursorShape"]] else { return "by key" }
        guard find("LOGIN shell") == ["terminal": ["terminal.shell", "terminal.shellArgs"]] else { return "by description: \(find("LOGIN shell"))" }
        guard find("itermcolors") == ["appearance": ["t.themes"]], find("preview").isEmpty else { return "panes: \(find("itermcolors")) \(find("preview"))" }
        guard find("keyboard shortcuts").isEmpty, find("  ").isEmpty, find("zzzz").isEmpty else { return "hidden, blank or nothing" }
        guard SettingsSearch.rows(in: "keyboard", of: prefs.declarations, hidden: []).map(\.key) == ["keys"],
              SettingsSearch.rows(in: "keyboard", of: prefs.declarations, hidden: ["keys"]).isEmpty else { return "keys under Keyboard" }
        // a setting declared at run time gets a section before Advanced, and is found
        prefs.declare(Setting.double("zoomer.level", 1, "Zoom level", "A plugin's.", in: 0.5...3))
        sections = SettingsSection.all(declared: prefs.sections, panes: panes.map(\.section) + ["plugins", "extra"])
        guard sections.map(\.id).suffix(4) == ["plugins", "zoomer", "extra", "advanced"], sections.first(where: { $0.id == "zoomer" })?.title == "Zoomer",
              find("zoom") == ["zoomer": ["zoomer.level"]] else { return "run-time section: \(sections.map(\.id))" }
        // a custom pane in one line
        return MainActor.assumeIsolated {
            for words in ["remote access", "pair computer", "windows pc"] {
                let found = SettingsSearch.results(words, sections: SettingsSection.fixed, declarations: [], panes: SettingsPanes.shared.all, hidden: [])
                guard found.map(\.id) == ["remote"] else { return "\(words): \(found.map(\.id))" }
            }
            SettingsPanes.shared.add(SettingsPane(id: "check.pane", section: "plugins", title: "Installed", icon: "shippingbox") { Text("x") })
            defer { SettingsPanes.shared.remove(id: "check.pane") }
            return SettingsPanes.shared.panes(in: "plugins").map(\.id) == ["plugins.list", "check.pane"] && SettingsPanes.shared.handledKeys == ["keys", "general.tabOrder", "general.hiddenTabs"] ? nil : "custom pane: \(SettingsPanes.shared.handledKeys)"
        }
    }

    /// A conflict names the other command; taking leaves it with none; a default is not stored; key presses.
    @MainActor private static func shortcutRules() -> String? {
        func cmd(_ id: String, _ keys: String?) -> Command { Command(id: id, title: { id }, shortcut: keys.flatMap(Shortcut.init), run: {}) }
        let all = [cmd("a", "cmd+d"), cmd("b", "shift+cmd+d"), cmd("c", nil)], d = Shortcut("cmd+d")!
        var o: [String: String] = [:]
        guard ShortcutEdits.conflict(d, for: "c", in: all, overrides: o)?.id == "a", ShortcutEdits.conflict(d, for: "a", in: all, overrides: o) == nil else { return "conflict" }
        o = ShortcutEdits.assign(d, to: "c", in: all, overrides: o, taking: true)
        guard o == ["a": "", "c": "cmd+d"], ShortcutEdits.effective(all[0], o) == nil, ShortcutEdits.conflict(d, for: "a", in: all, overrides: o)?.id == "c" else { return "take: \(o)" }
        o = ShortcutEdits.assign(d, to: "a", in: all, overrides: o, taking: true)  // reset a, taking it back
        guard o.isEmpty else { return "taking back a default: \(o)" }
        o = ShortcutEdits.assign(Shortcut("alt+cmd+b"), to: "b", in: all, overrides: o, taking: false)
        o = ShortcutEdits.assign(nil, to: "a", in: all, overrides: o, taking: false)
        guard o == ["b": "alt+cmd+b", "a": ""] else { return "assign: \(o)" }
        o = ShortcutEdits.assign(Shortcut("shift+cmd+d"), to: "b", in: all, overrides: o, taking: false)
        guard o == ["a": ""] else { return "back to a default is not stored: \(o)" }
        guard ShortcutEdits.reserved["cmd+q"] != nil, ShortcutEdits.reserved["cmd+d"] == nil else { return "reserved" }
        let presses: [(String, NSEvent.ModifierFlags, String?)] = [("P", [.command, .shift], "shift+cmd+p"), ("1", [.command, .option], "alt+cmd+1"),
            ("p", [.shift], nil), ("+", [.command], nil), ("\u{F700}", [.command], nil), ("\r", [.command], nil), (",", [.command], "cmd+,")]
        for (key, mods, want) in presses where ShortcutEdits.shortcut(key: key, modifiers: mods)?.text != want { return "key \(key.debugDescription)" }
        // bare keys: only for task commands; other conflicts count across all commands
        func task(_ id: String, _ keys: String?) -> Command { var c = cmd(id, nil); c.source = TaskKeys.source; c.shortcut = keys.flatMap(Shortcut.allowingBareKey); return c }
        guard ShortcutEdits.shortcut(key: "n", modifiers: [], allowingBare: true)?.text == "n", ShortcutEdits.shortcut(key: "n", modifiers: [], allowingBare: true)?.display == "N",
              ShortcutEdits.shortcut(key: "n", modifiers: [], allowingBare: false) == nil else { return "bare key press" }
        let tasks = [task("t1", "c"), task("t2", nil)], n = ShortcutEdits.shortcut(key: "n", modifiers: [], allowingBare: true)
        o = ShortcutEdits.assign(n, to: "t2", in: tasks, overrides: [:], taking: false)
        guard o == ["t2": "n"], ShortcutEdits.effective(tasks[1], o)?.display == "N" else { return "bare key for a task: \(o)" }
        guard ShortcutEdits.effective(cmd("m", nil), ["m": "n"]) == nil, ShortcutEdits.effective(cmd("m", nil), ["m": "cmd+n"]) != nil else { return "bare key for a menu command" }
        let r = CommandRegistry(), t3 = task("t3", nil)
        r.register(t3); r.setOverrides(["t3": "n"])
        guard r.shortcut(for: t3)?.display == "N" else { return "palette shows a bare key" }
        for key in ["\u{F72D}", "\u{F710}", "\u{3}"] where ShortcutEdits.shortcut(key: key, modifiers: [], allowingBare: true) != nil { return "a key without a name: \(key.debugDescription)" }
        for key in ["\u{F701}", "ö", "/"] where ShortcutEdits.shortcut(key: key, modifiers: [], allowingBare: true) == nil { return "bare \(key.debugDescription)" }
        var theme = cmd("theme", nil), save = cmd("save", nil)
        theme.source = "themes"; save.shortcut = Shortcut("cmd+s")
        guard ShortcutEdits.conflict(Shortcut("cmd+s")!, for: "theme", in: [save, theme], overrides: [:])?.id == "save" else { return "conflict across sources" }
        guard ShortcutEdits.conflict(n!, for: "t1", in: tasks + [theme], overrides: ["t2": "n"])?.id == "t2",
              ShortcutEdits.conflict(n!, for: "t1", in: tasks + [theme], overrides: ["theme": "n"]) == nil else { return "conflict over a bare key" }
        o = ShortcutEdits.assign(n, to: "t1", in: tasks, overrides: ["t2": "n"], taking: true)
        guard o == ["t1": "n"] else { return "taking a task key: \(o)" }
        o = ShortcutEdits.assign(n, to: "t2", in: tasks, overrides: ["t1": "n"], taking: true)
        guard o == ["t2": "n", "t1": ""] else { return "taking a task key with a default: \(o)" }
        return nil
    }

    /// `keys` in settings.json reaches the registry at once and after a change, and survives a restart.
    @MainActor private static func shortcutRoundTrip(_ home: String) -> String? {
        let file = URL(fileURLWithPath: home + "/keys-settings.json"), prefs = Preferences(file: file), r = CommandRegistry()
        let save = Command(id: "file.save", title: { "Save" }, shortcut: Shortcut("cmd+s"), run: {})
        r.register(save)
        prefs[.keys] = ["file.save": "alt+cmd+s"]
        ShortcutOverrides.follow(prefs, r)
        guard r.shortcut(for: save)?.text == "alt+cmd+s" else { return "at launch" }
        prefs[.keys] = ["file.save": ""]
        for _ in 0..<40 where r.shortcut(for: save) != nil { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
        guard r.shortcut(for: save) == nil else { return "after a change" }
        prefs[.keys] = ShortcutEdits.assign(Shortcut("ctrl+cmd+s"), to: "file.save", in: r.commands, overrides: prefs[.keys], taking: false)
        guard Preferences(file: file)[.keys] == ["file.save": "ctrl+cmd+s"] else { return "not saved" }
        for _ in 0..<40 where r.shortcut(for: save)?.text != "ctrl+cmd+s" { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
        return r.shortcut(for: save)?.text == "ctrl+cmd+s" ? nil : "the editor's change did not reach the registry"
    }

    /// Menu items get the registry's shortcut; two items with one title go to the right commands, and stay after a retitle.
    @MainActor private static func menuPatch() -> String? {
        let r = CommandRegistry()
        for (id, title, keys) in [("file.save", "Save", "cmd+s"), ("file.open", "Open", "cmd+o"), ("view.open", "Open", "shift+cmd+o")] {
            r.register(Command(id: id, title: { title }, shortcut: Shortcut(keys), run: {}))
        }
        let bar = NSMenu(), file = NSMenu(title: "File"), view = NSMenu(title: "View")
        func add(_ m: NSMenu, _ title: String, _ key: String, _ mods: NSEvent.ModifierFlags) -> NSMenuItem {
            let i = m.addItem(withTitle: title, action: nil, keyEquivalent: key); i.keyEquivalentModifierMask = mods; return i
        }
        let save = add(file, "Save", "s", .command), open = add(file, "Open", "o", .command), viewOpen = add(view, "Open", "o", [.command, .shift])
        bar.addItem(withTitle: "File", action: nil, keyEquivalent: "").submenu = file
        bar.addItem(withTitle: "View", action: nil, keyEquivalent: "").submenu = view
        r.setOverrides(["file.save": "alt+cmd+s", "view.open": "ctrl+cmd+o"])
        let ids = r.commands.map(\.id)
        ShortcutOverrides.apply(r, ids: ids, to: bar)
        guard Shortcut.of(save)?.text == "alt+cmd+s", Shortcut.of(open)?.text == "cmd+o", Shortcut.of(viewOpen)?.text == "ctrl+cmd+o" else {
            return "patched: \(ShortcutOverrides.describe(bar))"
        }
        viewOpen.title = "Open Here"
        r.setOverrides(["file.save": "", "view.open": "alt+cmd+o", "file.open": "ctrl+cmd+o"])
        ShortcutOverrides.apply(r, ids: ids, to: bar)
        guard save.keyEquivalent.isEmpty, Shortcut.of(viewOpen)?.text == "alt+cmd+o", Shortcut.of(open)?.text == "ctrl+cmd+o" else {
            return "again: \(ShortcutOverrides.describe(bar))"
        }
        guard ShortcutOverrides.describe(bar) == ["File > Save  -", "File > Open  ⌃⌘O", "View > Open Here  ⌥⌘O"] else { return "describe: \(ShortcutOverrides.describe(bar))" }
        // a command with no menu item is run by its shortcut; one in the menus is left to them
        r.register(Command(id: "theme.nord", title: { "Theme: Nord" }, run: {}))
        r.setOverrides(["theme.nord": "alt+cmd+n", "file.save": "cmd+s"])
        let menuIDs: Set<String> = ["file.save", "file.open", "view.open"]
        guard ShortcutOverrides.command(for: Shortcut("alt+cmd+n")!, in: r, menuBar: menuIDs)?.id == "theme.nord",
              ShortcutOverrides.command(for: Shortcut("cmd+s")!, in: r, menuBar: menuIDs) == nil else { return "a command without a menu item" }
        r.register(Command(id: "terminal.find", title: { "Find" }, shortcut: Shortcut("cmd+f"), run: {}))
        guard ShortcutOverrides.command(for: Shortcut("cmd+f")!, in: r, menuBar: menuIDs) == nil else { return "a terminal's key taken outside a terminal" }
        return nil
    }

    /// iTerm2 and Ghostty files map onto the slots; a bad file says why; export then import is the same theme.
    private static func themeFiles() -> String? {
        func entry(_ key: String, _ r: Double, _ g: Double, _ b: Double) -> String {
            "<key>\(key)</key><dict><key>Color Space</key><string>sRGB</string><key>Red Component</key><real>\(r)</real><key>Green Component</key><real>\(g)</real><key>Blue Component</key><real>\(b)</real></dict>"
        }
        let iterm = #"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>"#
            + entry("Background Color", 0.1568627, 0.1647059, 0.2117647) + entry("Foreground Color", 0.972549, 0.972549, 0.9490196)
            + entry("Cursor Color", 1, 0.4745098, 0.7764706) + entry("Selection Color", 0.2666667, 0.2784314, 0.3529412)
            + entry("Ansi 1 Color", 1, 0.3333333, 0.3333333) + entry("Ansi 2 Color", 0.3137255, 0.9803922, 0.4823529)
            + entry("Ansi 8 Color", 0.3843137, 0.4470588, 0.6431373) + entry("Ansi 15 Color", 1, 1, 1) + "</dict></plist>"
        guard let i = try? ThemeFiles.read(Data(iterm.utf8), name: "Dracula") else { return "iTerm2 file not read" }
        guard i.name == "Dracula", i.dark, i[.bg] == 0x282A36, i[.text] == 0xF8F8F2, i[.accent] == 0xFF79C6, i[.selection] == 0x44475A,
              i[.error] == 0xFF5555, i[.green] == 0x50FA7B, i[.comment] == 0x6272A4, i[.primary] == 0xFFFFFF,
              i[.blue] == Palette.architectDark.ansi[4], Palette.Slot.allCases.allSatisfy({ i.colors[$0] != nil }) else { return "iTerm2 mapping: \(i.css)" }
        let ghostty = """
        # Solarized-ish
        background = fdf6e3
        foreground = #586e75
        cursor-color = #b58900
        selection-background=eee8d5
        font-size = 13
        palette = 0=#073642
        palette = 1 = #dc322f
        palette = 4=#268bd2
        palette = 8=#002b36
        palette = 200=#ffffff
        """
        guard let g = try? ThemeFiles.read(Data(ghostty.utf8), name: "Solar") else { return "Ghostty file not read" }
        guard g.name == "Solar", !g.dark, g[.bg] == 0xFDF6E3, g[.text] == 0x586E75, g[.accent] == 0xB58900, g[.selection] == 0xEEE8D5,
              g[.error] == 0xDC322F, g[.blue] == 0x268BD2, g[.primary] == 0x073642, g[.secondary] == 0x002B36, g[.comment] == 0x002B36 else { return "Ghostty mapping: \(g.css)" }
        func why(_ text: String) -> String {
            do { _ = try ThemeFiles.read(Data(text.utf8), name: "x"); return "" } catch { return error.localizedDescription }
        }
        let binary = (try? ThemeFiles.read(Data([0xFF, 0xFE, 0x00, 0x81, 0x9F]), name: "x")) == nil
        guard binary, why("hello there") == ThemeFiles.notATheme, why("background = 000000\npalette = 3=nope").contains("Line 2"),
              why("background = 000000").contains("no foreground"), why(#"{"a":1}"#).contains("not an Architect theme"),
              why(#"<?xml version="1.0"?><plist version="1.0"><dict></dict></plist>"#).contains("no Background Color") else { return "bad files" }
        for p in Palette.builtIn {
            guard let back = try? ThemeFiles.read(ThemeFiles.export(p), name: "ignored") else { return "\(p.name) did not come back" }
            guard back.colors == p.colors, back.name == p.name, back.dark == p.dark, back.id != p.id else { return "\(p.name) changed on the way" }
        }
        return nil
    }

    /// Theme, Claude Code, a page per section of flagged settings in flag order, projects; a run-time flag joins in.
    private static func welcomeSteps(_ home: String) -> String? {
        let steps = WelcomeStep.steps(Setting.builtIn)
        guard steps.map(\.id) == ["theme", "claude", "settings.terminal", "settings.editor", "settings.notifications", "settings.browser", "projects"] else { return "steps: \(steps.map(\.id))" }
        guard steps[2].settings.map(\.key) == ["terminal.fontSize", "terminal.newPlacement"], steps[3].settings.map(\.key) == ["editor.fontSize"],
              steps[4].settings.map(\.key) == ["notifications.claudeFinished", "notifications.claudeNeedsInput"], steps[2].title == "Terminal" else { return "flagged settings" }
        let prefs = Preferences(file: URL(fileURLWithPath: home + "/wizard-settings.json"))
        prefs.declare(Setting.bool("zoomer.on", true, "Zoom", "A plugin's.").askedOnFirstRun(25))
        prefs.declare(Setting.bool("notifications.early", true, "Early", "Asked first.").askedOnFirstRun(5))
        let more = WelcomeStep.steps(prefs.declarations)
        guard more.map(\.id) == ["theme", "claude", "settings.notifications", "settings.terminal", "settings.editor", "settings.zoomer", "settings.browser", "projects"],
              more[2].settings.map(\.key) == ["notifications.early", "notifications.claudeFinished", "notifications.claudeNeedsInput"] else { return "run-time flags: \(more.map(\.id))" }
        return nil
    }
}
