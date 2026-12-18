import Foundation

extension Check {
    /// Ids of the menu items that existed before the registry. Every one must stay registered.
    static let oldCommandIds = [
        "file.new", "window.new", "terminal.new", "terminal.splitRight", "terminal.splitDown", "file.goTo",
        "window.close", "file.save", "app.welcome", "app.quitAll", "view.toggleSidebar",
    ]

    static func commands() -> String? {
        for t in ["cmd+shift+p", "cmd+1", "alt+cmd+j", "ctrl+alt+shift+cmd+x"] {
            guard let s = Shortcut(t), Shortcut(s.text) == s else { return "round trip \(t)" }
        }
        guard Shortcut("shift+cmd+p")?.text == "shift+cmd+p", Shortcut("cmd+shift+p") == Shortcut("shift+cmd+P") else { return "canonical" }
        for bad in ["", "cmd+", "p", "shift+p", "cmd+shift", "cmd+cmd+p", "hyper+p", "cmd+ab"] where Shortcut(bad) != nil { return "accepted \(bad)" }
        guard Shortcut("cmd+shift+p")?.keyboardShortcut.modifiers == [.command, .shift] else { return "keyboard shortcut" }
        // The shortcuts the menus had before the registry: each must still be there and read back.
        let before = ["file.new": "⌘N", "window.new": "⇧⌘N", "terminal.new": "⌘T", "terminal.splitRight": "⌘D", "terminal.splitDown": "⇧⌘D",
                      "file.goTo": "⌘P", "window.close": "⌘W", "file.save": "⌘S", "view.toggleSidebar": "⌘B"]
        guard CommandRegistry.defaultKeys("tab.overview") == "cmd+1", CommandRegistry.defaultKeys("tab.runtime") == "cmd+9", CommandRegistry.defaultKeys("tab.disk") == nil else { return "tab shortcuts" }
        for (_, _, keys) in CommandRegistry.menuBar where keys != nil && Shortcut(keys!) == nil { return "unreadable default \(keys!)" }
        for (id, keys) in before where CommandRegistry.defaultKeys(id).flatMap({ Shortcut($0) })?.display != keys { return "default shortcut of \(id)" }
        return MainActor.assumeIsolated { registry() }
    }

    @MainActor private static func registry() -> String? {
        let r = CommandRegistry()
        var ran = ""
        func cmd(_ id: String, _ title: String, _ s: String? = nil, enabled: Bool = true) -> Command {
            Command(id: id, title: { title }, shortcut: s.flatMap(Shortcut.init), enabled: { enabled }, run: { ran = id })
        }
        for id in oldCommandIds { r.register(cmd(id, id, "cmd+9")) }
        r.register(cmd("terminal.splitRight", "Split Terminal Right", "cmd+d"))  // same id again replaces
        r.register(cmd("tab.sessions", "Sessions"))
        r.register(cmd("tab.disk", "Disk", enabled: false))
        r.register(cmd("tab.overview", "Overview"))
        guard Set(r.commands.map(\.id)).count == r.commands.count else { return "duplicate ids" }
        let missing = oldCommandIds.filter { r.command($0) == nil }
        guard missing.isEmpty else { return "missing \(missing)" }
        let split = r.command("terminal.splitRight")!
        guard r.shortcut(for: split)?.text == "cmd+d" else { return "default" }
        r.setOverrides(["terminal.splitRight": "alt+cmd+j"])
        guard r.shortcut(for: split)?.text == "alt+cmd+j" else { return "override" }
        r.setOverrides(["terminal.splitRight": ""])
        guard r.shortcut(for: split) == nil else { return "empty override removes" }
        let found = CommandRegistry.filter("sess", in: r.commands, recent: []).map(\.id)
        guard found == ["tab.sessions"] else { return "fuzzy \(found)" }
        guard !CommandRegistry.filter("", in: r.commands, recent: []).contains(where: { $0.id == "tab.disk" }),
              CommandRegistry.filter("dsk", in: r.commands, recent: []).isEmpty else { return "disabled listed" }
        r.run(r.command("tab.overview")!)
        guard ran == "tab.overview", CommandRegistry.filter("", in: r.commands, recent: r.recent).first?.id == "tab.overview" else { return "recent first" }
        return nil
    }
}
