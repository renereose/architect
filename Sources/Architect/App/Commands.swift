import SwiftUI
import Observation

/// A key combination, written as text ("cmd+shift+p", "alt+cmd+j") so it can be saved and edited by hand.
struct Shortcut: Equatable, Hashable {
    var key: Character
    var command = false, shift = false, option = false, control = false

    /// Keys written as a word: "f7", "return", "left". Their characters are the ones AppKit and SwiftUI use.
    static let namedKeys: [String: Character] = {
        var m: [String: Character] = ["return": "\r", "escape": "\u{1B}", "space": " ", "tab": "\t", "delete": "\u{7F}",
                                      "up": "\u{F700}", "down": "\u{F701}", "left": "\u{F702}", "right": "\u{F703}"]
        for n in 1...12 { m["f\(n)"] = Character(UnicodeScalar(0xF704 + UInt32(n - 1))!) }
        return m
    }()
    /// The word for a key, if it has one.
    static func name(of key: Character) -> String? { namedKeys.first { $0.value == key }?.key }
    private var isFunctionKey: Bool { (0xF704...0xF70F).contains(key.unicodeScalars.first!.value) }

    /// Nil for text that is not a shortcut: no key, an unknown word, a repeated modifier, a key with no
    /// command, option or control (that would steal plain typing; function keys may stand alone or with shift).
    init?(_ text: String) {
        var parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        // ponytail: the plus key itself cannot be written ("cmd++" is rejected); ceiling is one missing key.
        guard let last = parts.popLast(), let key = Self.namedKeys[last] ?? (last.count == 1 ? last.first : nil) else { return nil }
        self.key = key
        for word in parts {
            switch word {
            case "cmd", "command": guard !command else { return nil }; command = true
            case "shift": guard !shift else { return nil }; shift = true
            case "alt", "opt", "option": guard !option else { return nil }; option = true
            case "ctrl", "control": guard !control else { return nil }; control = true
            default: return nil
            }
        }
        guard command || option || control || isFunctionKey else { return nil }
    }

    /// The canonical text, which `init?(_:)` reads back to the same value.
    var text: String {
        var words: [String] = []
        if control { words.append("ctrl") }
        if option { words.append("alt") }
        if shift { words.append("shift") }
        if command { words.append("cmd") }
        return (words + [Self.name(of: key) ?? String(key)]).joined(separator: "+")
    }

    /// For showing, as in menus: ⇧⌘P.
    var display: String {
        let shown = ["return": "↩", "escape": "⎋", "space": "Space", "tab": "⇥", "delete": "⌫", "up": "↑", "down": "↓", "left": "←", "right": "→"]
        let name = Self.name(of: key)
        return (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "")
            + (name.map { shown[$0] ?? $0.uppercased() } ?? String(key).uppercased())
    }

    var keyboardShortcut: KeyboardShortcut {
        var m: EventModifiers = []
        if command { m.insert(.command) }
        if shift { m.insert(.shift) }
        if option { m.insert(.option) }
        if control { m.insert(.control) }
        return KeyboardShortcut(KeyEquivalent(key), modifiers: m)
    }
}

struct Command: Identifiable {
    /// Stable, dotted: "terminal.splitRight". Plugins and saved overrides refer to it.
    let id: String
    /// Read at each draw, so a title can follow state ("New Terminal" or "New Browser Tab").
    var title: () -> String
    var group: String?
    var shortcut: Shortcut?
    var enabled: () -> Bool = { true }
    var run: () -> Void
    /// Who registered it, so a whole set (projects, themes, one plugin) can be replaced together.
    var source: String?
    /// Task commands may be bound to a bare key, which the board's own key handling runs. Others need a modifier.
    var allowsBareKey: Bool { source == TaskKeys.source }
}

/// Every command of the app. Observable, so the menu bar and the palette follow when commands or overrides change.
@MainActor @Observable
final class CommandRegistry {
    /// Holds the menu bar's commands from the start, with no action yet: SwiftUI builds the menu bar before any
    /// window exists, leaves out a menu that is empty then, and does not give an existing item a shortcut later.
    /// The app registers each again with its action when the window appears.
    static let shared: CommandRegistry = {
        let r = CommandRegistry()
        for (id, title, keys) in menuBar { r.register(Command(id: id, title: { title }, shortcut: keys.flatMap { Shortcut($0) }, run: {})) }
        return r
    }()

    /// The commands in the menu bar: id, title, default shortcut as text. One table, so the self-test can check
    /// that each shortcut reads back and the shortcut editor can offer "reset".
    nonisolated static let menuBar: [(id: String, title: String, keys: String?)] = [
        ("file.new", "New File", "cmd+n"), ("window.new", "New Window", "shift+cmd+n"), ("terminal.new", "New Terminal", "cmd+t"),
        ("terminal.splitRight", "Split Terminal Right", "cmd+d"), ("terminal.splitDown", "Split Terminal Down", "shift+cmd+d"),
        ("file.goTo", "Go to File…", "cmd+p"), ("palette.open", "Command Palette…", "shift+cmd+p"), ("window.close", "Close", "cmd+w"),
        ("file.save", "Save", "cmd+s"), ("terminals.nextWaiting", "Go to Next Waiting Terminal", "shift+cmd+u"), ("app.welcome", "Welcome to Architect…", nil), ("app.quitAll", "Quit and Stop All Terminals", nil),
        ("view.toggleSidebar", "Hide Sidebar", "cmd+b"),
    ] + ProjectTab.allCases.enumerated().map { i, t in ("tab.\(t)", t.rawValue, i < 9 ? "cmd+\(i + 1)" : nil) }
    nonisolated static func defaultKeys(_ id: String) -> String? { menuBar.first { $0.id == id }?.keys }

    private(set) var commands: [Command] = [] { didSet { revision += 1 } }
    /// Command id to shortcut text. Wins over the default; "" removes the shortcut. Set through `setOverrides`.
    private(set) var overrides: [String: String] = [:] { didSet { revision += 1 } }
    /// Counts changes to the commands and overrides. The menu bar is rebuilt from it: SwiftUI does not follow an
    /// observable object inside `.commands`, only the app's own state.
    private(set) var revision = 0
    var paletteOpen = false
    /// Newest first, kept in memory only.
    private(set) var recent: [String] = []

    /// Adds a command, or replaces the one with the same id.
    func register(_ command: Command) {
        if let i = commands.firstIndex(where: { $0.id == command.id }) { commands[i] = command } else { commands.append(command) }
    }

    func unregister(id: String) { commands.removeAll { $0.id == id } }

    /// Replaces everything registered under `source` with `new`.
    func replace(source: String, with new: [Command]) {
        commands.removeAll { $0.source == source }
        new.forEach { var c = $0; c.source = source; register(c) }
    }

    /// The single place the settings write to.
    func setOverrides(_ map: [String: String]) { overrides = map }

    func command(_ id: String) -> Command? { commands.first { $0.id == id } }

    func shortcut(for command: Command) -> Shortcut? {
        guard let text = overrides[command.id] else { return command.shortcut }
        return command.allowsBareKey ? Shortcut.allowingBareKey(text) : Shortcut(text)  // "" or bad text: no shortcut
    }

    func run(_ command: Command) {
        recent.removeAll { $0 == command.id }
        recent.insert(command.id, at: 0)
        command.run()
    }

    /// What the palette lists: enabled commands only. Empty query: recently used first, then registration order.
    /// Otherwise the file picker's fuzzy ranking over the titles.
    static func filter(_ query: String, in commands: [Command], recent: [String]) -> [Command] {
        let usable = commands.filter { $0.enabled() }
        if query.isEmpty {
            let rank = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            return usable.enumerated().sorted { (rank[$0.element.id] ?? .max, $0.offset) < (rank[$1.element.id] ?? .max, $1.offset) }.map(\.element)
        }
        var seen = Set<String>()  // two commands may share a title
        return CodeFiles.rank(query, in: usable.map { $0.title() }).flatMap { t in usable.filter { $0.title() == t } }.filter { seen.insert($0.id).inserted }
    }
}
