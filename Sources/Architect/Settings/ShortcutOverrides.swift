import AppKit
import Observation

/// Brings the `keys` setting to the commands and the menu bar. SwiftUI builds a menu item once and does not apply a
/// changed shortcut to it (seen on macOS 27: the item kept its old key equivalent though the registry had the new one,
/// and its items carry no id to find them by). So after each change, when a menu opens, and before each key press
/// with a modifier, the menu bar's items are given the registry's shortcut here.
@MainActor enum ShortcutOverrides {
    /// Gives the registry the overrides saved in `keys`, now and after every change, from the window or a hand edit.
    static func follow() { follow(.shared, .shared) { PluginManager.shared.keys } }

    /// `below` is what sits under the owner's own keys: the shortcuts that plugins bring (see PluginManager.applyKeys,
    /// which writes the same merge when plugins change).
    static func follow(_ prefs: Preferences, _ registry: CommandRegistry, below: @escaping () -> [String: String] = { [:] }) {
        let keys = withObservationTracking { prefs[.keys] } onChange: {
            DispatchQueue.main.async { follow(prefs, registry, below: below) }
        }
        let merged = below().merging(keys) { $1 }
        if registry.overrides != merged { registry.setOverrides(merged) }
    }

    /// Set while the shortcut editor records keys, so a press it is taking does not run a command.
    static var recording = false

    /// Keeps the menu bar's shortcuts in step with the registry from now on, and runs commands that have a shortcut
    /// but no menu item (a theme, a project, a plugin's command), as the menus do for theirs.
    static func start() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard !event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
            let pressed = ShortcutEdits.shortcut(event)
            return MainActor.assumeIsolated {
                apply()
                guard !recording, let pressed, let c = command(for: pressed, in: .shared, menuBar: Set(CommandRegistry.menuBar.map(\.id))) else { return false }
                CommandRegistry.shared.run(c)
                return true
            } ? nil : event
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { apply() }
        }
        watch()
    }

    private static func watch() {
        withObservationTracking { _ = CommandRegistry.shared.revision } onChange: {
            DispatchQueue.main.async { apply(); watch() }  // after SwiftUI has had its turn with the menus
        }
        apply()
    }

    /// Which command each menu item is, once known: items that SwiftUI builds again are new objects and found again.
    private static let known = NSMapTable<NSMenuItem, NSString>.weakToStrongObjects()

    /// Sets each menu item of a command to the command's shortcut. An item is matched to a command by its title among
    /// the menu-bar commands; when two share a title, the one whose shortcut the item still has wins, and a matched
    /// item keeps its command after it is retitled ("Hide Sidebar" to "Show Sidebar").
    static func apply() { apply(.shared, ids: CommandRegistry.menuBar.map(\.id), to: NSApp?.mainMenu) }

    static func apply(_ registry: CommandRegistry, ids: [String], to menu: NSMenu?) {
        guard let menu else { return }
        let commands = ids.compactMap(registry.command)
        var claimed = Set<String>()
        func walk(_ m: NSMenu) {
            for item in m.items where !item.isSeparatorItem {
                if let sub = item.submenu { walk(sub); continue }
                var id = known.object(forKey: item).map { $0 as String }
                if let k = id, !commands.contains(where: { $0.id == k }) || claimed.contains(k) { id = nil }
                guard let id = id ?? match(item, commands, registry, claimed), let c = registry.command(id) else { continue }
                known.setObject(id as NSString, forKey: item)
                claimed.insert(id)
                let s = registry.shortcut(for: c)
                let key = s.map { String($0.key) } ?? "", mask = s.map(modifiers) ?? []
                if item.keyEquivalent != key { item.keyEquivalent = key }
                if item.keyEquivalentModifierMask != mask { item.keyEquivalentModifierMask = mask }
            }
        }
        walk(menu)
    }

    private static func match(_ item: NSMenuItem, _ commands: [Command], _ registry: CommandRegistry, _ claimed: Set<String>) -> String? {
        let named = commands.filter { c in
            !claimed.contains(c.id) && (c.title() == item.title || CommandRegistry.menuBar.contains { $0.id == c.id && $0.title == item.title })
        }
        // ponytail: two same-titled commands that both have no shortcut on their item cannot be told apart; the first wins.
        let current = Shortcut.of(item)
        return (named.first { registry.shortcut(for: $0) == current || $0.shortcut == current } ?? named.first)?.id
    }

    /// The enabled command without a menu item that has this shortcut. The editor's and the terminals' commands are
    /// left to their own key handling (CodeCommands, TerminalCommands), which knows where the keyboard is: ⌘F in the
    /// editor must not search a terminal.
    static func command(for s: Shortcut, in registry: CommandRegistry, menuBar: Set<String>) -> Command? {
        registry.commands.first {
            !menuBar.contains($0.id) && $0.source != "code" && $0.source != "tasks" && !$0.id.hasPrefix("terminal.") && registry.shortcut(for: $0) == s && $0.enabled()
        }
    }

    static func modifiers(_ s: Shortcut) -> NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        if s.command { m.insert(.command) }
        if s.shift { m.insert(.shift) }
        if s.option { m.insert(.option) }
        if s.control { m.insert(.control) }
        return m
    }

    /// The menu bar as text, "File > Save  ⌥⌘S", to prove what it holds.
    static func describe(_ menu: NSMenu?, path: String = "") -> [String] {
        (menu?.items ?? []).flatMap { item -> [String] in
            if item.isSeparatorItem { return [] }
            if let sub = item.submenu { return describe(sub, path: path + item.title + " > ") }
            return [path + item.title + "  " + (Shortcut.of(item)?.display ?? (item.keyEquivalent.isEmpty ? "-" : item.keyEquivalent))]
        }
    }
}

extension Shortcut {
    /// What a menu item has as its key equivalent, when that is a shortcut.
    static func of(_ item: NSMenuItem) -> Shortcut? {
        guard !item.keyEquivalent.isEmpty else { return nil }
        // An upper-case key equivalent implies Shift.
        let shifted = item.keyEquivalent != item.keyEquivalent.lowercased()
        return ShortcutEdits.shortcut(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask.union(shifted ? .shift : []))
    }
}
