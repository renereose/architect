import AppKit

/// The board's commands and their keys, as in Linear. Each is in the palette and the shortcut editor; its key acts
/// only where `Place.allows` says, through the board's own key monitor (TasksView), since most are single letters
/// that must not steal typing anywhere else. `ShortcutOverrides` leaves them alone.
enum TaskKeys {
    static let source = "tasks"

    /// Id, title and default shortcut, which may be a bare key ("c", "shift+d", "space").
    static let table: [(id: String, title: String, keys: String?)] = [
        ("tasks.new", "New Task", "c"), ("tasks.open", "Open Task", "return"), ("tasks.peek", "Peek at Task", "space"),
        ("tasks.back", "Close Peek or Clear Selection", "escape"),
        ("tasks.down", "Next Task", "j"), ("tasks.up", "Previous Task", "k"),
        ("tasks.left", "Task in the Column on the Left", "left"), ("tasks.right", "Task in the Column on the Right", "right"),
        ("tasks.select", "Select Task", "x"),
        ("tasks.extendDown", "Extend Selection Down", "shift+down"), ("tasks.extendUp", "Extend Selection Up", "shift+up"),
        ("tasks.extendLeft", "Extend Selection Left", "shift+left"), ("tasks.extendRight", "Extend Selection Right", "shift+right"),
        ("tasks.selectAll", "Select All in Group", "cmd+a"),
        ("tasks.status", "Set Status…", "s"), ("tasks.priority", "Set Priority…", "p"), ("tasks.labels", "Set Labels…", "l"),
        ("tasks.assignee", "Assign…", "a"), ("tasks.estimate", "Set Estimate…", "e"), ("tasks.dueDate", "Set Due Date…", "shift+d"),
        ("tasks.delete", "Delete Task…", "cmd+delete"), ("tasks.copyId", "Copy Task ID", "cmd+."),
        ("tasks.copyBranch", "Copy Branch Name", "shift+cmd+."), ("tasks.actions", "Task Actions…", "cmd+k"),
        ("tasks.search", "Search Tasks", "/"), ("tasks.addFilter", "Add Filter…", "f"),
        ("tasks.moveRight", "Move to the Next Column", "alt+cmd+right"), ("tasks.moveLeft", "Move to the Previous Column", "alt+cmd+left"),
        ("tasks.toggleLayout", "Switch Between Board and List", nil), ("tasks.toggleCanceled", "Show or Hide Canceled Tasks", nil),
        ("tasks.saveView", "Save View…", nil),
    ]

    /// Keys that also run a command and are not rebound: the arrows beside J and K, ⌘F beside /. A command's own
    /// shortcut wins over these.
    static let aliases: [String: String] = ["down": "tasks.down", "up": "tasks.up", "cmd+f": "tasks.search"]

    /// Held down, these repeat; the rest act once per press.
    static let repeating: Set<String> = ["tasks.down", "tasks.up", "tasks.left", "tasks.right", "tasks.extendDown", "tasks.extendUp",
                                         "tasks.extendLeft", "tasks.extendRight"]

    /// The commands of the table, for `CommandRegistry.replace(source:with:)`.
    @MainActor static func commands(title: @escaping (String) -> String? = { _ in nil }, enabled: @escaping (String) -> Bool,
                                    run: @escaping (String) -> Void) -> [Command] {
        table.map { row in
            Command(id: row.id, title: { title(row.id) ?? row.title }, group: "Tasks", shortcut: row.keys.flatMap { Shortcut.allowingBareKey($0) },
                    enabled: { enabled(row.id) }, run: { run(row.id) }, source: source)
        }
    }

    /// Where the keyboard is when a key is pressed.
    struct Place: Equatable {
        var tasksShown = true
        /// The key window is the main window, the one with the board.
        var mainKeyWindow = true
        var sheet = false
        var palette = false
        /// A text field or text view has the keyboard.
        var typing = false

        var allows: Bool { tasksShown && mainKeyWindow && !sheet && !palette && !typing }
    }

    /// The enabled task command a key press runs, if any. Pure, so the self-test covers it without a window.
    @MainActor static func command(for pressed: Shortcut, at place: Place, in commands: [Command], overrides: [String: String]) -> Command? {
        guard place.allows else { return nil }
        let ours = commands.filter { $0.source == source }
        if let c = ours.first(where: { shortcut(for: $0, overrides) == pressed }) { return c.enabled() ? c : nil }
        return aliases[pressed.text].flatMap { id in ours.first { $0.id == id && $0.enabled() } }
    }

    /// A task command's shortcut: the owner's from the `keys` setting when there is one (which may be a bare key), else its own.
    static func shortcut(for c: Command, _ overrides: [String: String]) -> Shortcut? {
        guard let text = overrides[c.id] else { return c.shortcut }
        return Shortcut.allowingBareKey(text)
    }

    /// The shortcut of a key press, bare keys included. `key` is the key as typed without modifiers, so ⇧⌘. is ".".
    /// Nil for a key with neither a sign nor a name here, such as Page Down or F13.
    static func shortcut(key: String?, modifiers m: NSEvent.ModifierFlags) -> Shortcut? {
        guard let key, key.count == 1, let ch = key.lowercased().first else { return nil }
        let name = Shortcut.name(of: ch)
        if name == nil, let kind = ch.unicodeScalars.first?.properties.generalCategory, kind == .privateUse || kind == .control { return nil }
        var words: [String] = []
        if m.contains(.control) { words.append("ctrl") }
        if m.contains(.option) { words.append("alt") }
        if m.contains(.shift) { words.append("shift") }
        if m.contains(.command) { words.append("cmd") }
        return Shortcut.allowingBareKey((words + [name ?? String(ch)]).joined(separator: "+"))
    }
}

extension Shortcut {
    /// Also reads a bare key or Shift and a key ("c", "shift+d"), which `init?(_:)` refuses because elsewhere it
    /// would steal typing. Only the board's own key handling runs such a shortcut.
    /// A static function rather than an init, so `Shortcut.init` stays unambiguous as a function value.
    static func allowingBareKey(_ text: String) -> Shortcut? {
        if let s = Shortcut(text) { return s }
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
        guard parts.count == 1 || (parts.count == 2 && parts[0] == "shift"), var s = Shortcut("cmd+" + text) else { return nil }
        s.command = false
        return s
    }
}
