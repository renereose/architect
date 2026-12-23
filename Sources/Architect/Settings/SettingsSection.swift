import Foundation

/// A section of the Settings window: a row in its sidebar. The twelve below always show, in this order; a section that
/// only a run-time declaration or a custom pane names is added before Advanced, so a plugin's settings appear by themselves.
struct SettingsSection: Identifiable, Equatable {
    let id: String
    let title: String
    let icon: String
    /// What the section is for. Shown in place of rows while it has none.
    let blurb: String

    static let fixed: [SettingsSection] = [
        .init(id: "general", title: "General", icon: "gearshape", blurb: "How Architect starts, quits and opens projects."),
        .init(id: "appearance", title: "Appearance", icon: "paintpalette", blurb: "Themes, density and text size."),
        .init(id: "terminal", title: "Terminal", icon: "terminal", blurb: "Font, cursor, shell and scrollback of the terminals."),
        .init(id: "editor", title: "Editor", icon: "chevron.left.forwardslash.chevron.right", blurb: "Font, indentation, wrapping and saving in the code editor."),
        .init(id: "keyboard", title: "Keyboard", icon: "keyboard", blurb: "The shortcut of every command."),
        .init(id: "agents", title: "Agents", icon: "sparkles", blurb: "Claude Code and the other coding agents Architect works with."),
        .init(id: "notifications", title: "Notifications", icon: "bell", blurb: "When Architect tells you that an agent finished or needs you."),
        .init(id: "browser", title: "Browser", icon: "globe", blurb: "The browser tab: home page and console."),
        .init(id: "storage", title: "Storage", icon: "internaldrive", blurb: "Where Storage looks for build folders, and when it warns about a full disk."),
        .init(id: "remote", title: "Remote access", icon: "desktopcomputer", blurb: "The computers whose projects this Mac can open."),
        .init(id: "plugins", title: "Plugins", icon: "puzzlepiece.extension", blurb: "Plugins you install, and their settings, will be listed here."),
        .init(id: "advanced", title: "Advanced", icon: "wrench.and.screwdriver", blurb: "The data folder, settings.json and starting over."),
    ]

    /// Declaration sections shown under another name: the `keys` setting belongs to Keyboard.
    static let aliases = ["keys": "keyboard"]

    /// The window section of a declaration's section.
    static func id(for declared: String) -> String { aliases[declared] ?? declared }

    /// The fixed sections, then any other that a declaration or a pane names, before Advanced.
    static func all(declared: [String], panes: [String]) -> [SettingsSection] {
        let known = Set(fixed.map(\.id))
        var extra: [String] = []
        for id in declared.map(id(for:)) + panes where !known.contains(id) && !extra.contains(id) { extra.append(id) }
        let added = extra.map { SettingsSection(id: $0, title: Setting.words($0), icon: "square.grid.2x2", blurb: "") }
        return fixed.dropLast() + added + fixed.suffix(1)
    }

    /// The name shown for a section id, known or not.
    static func title(of id: String) -> String { fixed.first { $0.id == id }?.title ?? Setting.words(id) }
}
