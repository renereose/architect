import AppKit

/// The terminal commands. Each is in the palette; its shortcut (the default, or the owner's from settings) works while
/// the Sessions tab is in front, through a key monitor, since these are not in the menu bar. Arrows and Return are
/// written as ← → ↑ ↓ ↩ in a shortcut.
extension Terminals {
    /// Their keys mean something else outside a terminal (⌘F, ⌘K, ⌘+), so they act only while one has the keyboard.
    private static let inTerminalOnly: Set<String> = ["terminal.find", "terminal.clear", "terminal.textBigger", "terminal.textSmaller", "terminal.textReset"]
    private static let ids = ["terminal.find", "terminal.clear", "terminal.textBigger", "terminal.textSmaller", "terminal.textReset",
                              "terminal.zoom", "terminal.focusNext", "terminal.focusPrevious", "terminal.focusLeft", "terminal.focusRight",
                              "terminal.focusUp", "terminal.focusDown", "terminal.moveLeft", "terminal.moveRight", "terminal.moveUp",
                              "terminal.moveDown", "terminal.equalize", "terminal.rename", "terminal.kill"]

    /// The terminals of the computer whose project shows. Only this Mac's register the commands.
    var front: Terminals { Remote.shared.shown?.terminals ?? self }

    func registerCommands() {
        func add(_ id: String, _ title: @escaping @autoclosure () -> String, _ keys: String?, panes: Int = 1, run: @escaping (UUID, String) -> Void) {
            CommandRegistry.shared.register(Command(id: id, title: title, group: "Terminal", shortcut: keys.flatMap { Shortcut($0) },
                enabled: { [weak self] in self?.front.current.map { self?.front.paneIDs($0.project).count ?? 0 >= panes } ?? false },
                run: { [weak self] in if let c = self?.front.current { run(c.project, c.pane) } }))
        }
        add("terminal.find", "Find in Terminal…", "cmd+f") { [weak self] in self?.front.find($1) }
        add("terminal.clear", "Clear Terminal", "cmd+k") { [weak self] in self?.front.clear($1) }
        add("terminal.textBigger", "Bigger Terminal Text", "cmd+=") { _, _ in Self.textSize(by: 1) }
        add("terminal.textSmaller", "Smaller Terminal Text", "cmd+-") { _, _ in Self.textSize(by: -1) }
        add("terminal.textReset", "Default Terminal Text Size", "cmd+0") { _, _ in Self.textSize(by: nil) }
        add("terminal.zoom", self.front.current.flatMap { self.front.zoomedPane($0.project) } == nil ? "Zoom Pane" : "Unzoom Pane", "shift+cmd+↩", panes: 2) { [weak self] p, _ in self?.front.toggleZoom(p) }
        add("terminal.focusNext", "Focus Next Pane", "cmd+]", panes: 2) { [weak self] p, _ in self?.front.focusPane(step: 1, in: p) }
        add("terminal.focusPrevious", "Focus Previous Pane", "cmd+[", panes: 2) { [weak self] p, _ in self?.front.focusPane(step: -1, in: p) }
        for (edge, name, key) in [(PaneEdge.left, "Left", "←"), (.right, "Right", "→"), (.top, "Up", "↑"), (.bottom, "Down", "↓")] {
            let place = edge == .top ? "Above" : edge == .bottom ? "Below" : "on the \(name)"
            add("terminal.focus\(name)", "Focus Pane \(place)", "alt+cmd+\(key)", panes: 2) { [weak self] p, _ in self?.front.focusPane(edge, in: p) }
            add("terminal.move\(name)", "Move Pane \(name)", "shift+alt+cmd+\(key)", panes: 2) { [weak self] p, _ in self?.front.movePane(edge, in: p) }
        }
        add("terminal.equalize", "Equalize Panes", "ctrl+cmd+=", panes: 2) { [weak self] p, _ in self?.front.equalize(p) }
        add("terminal.rename", "Rename Terminal…", nil) { [weak self] in self?.front.renaming = $1 }
        add("terminal.kill", "Kill Terminal…", nil) { [weak self] in self?.front.end($1) }
    }

    /// ⌘+ and ⌘- change the size setting by a point (so every terminal follows), ⌘0 puts back the default.
    static func textSize(by step: Double?) {
        let p = Preferences.shared
        guard let step else { p.set(.terminalFontSize, nil); return }
        p[.terminalFontSize] = min(72, max(6, (p[.terminalFontSize] + step).rounded()))
    }

    /// The command a key press runs, if it is one of ours and may run where the keyboard is.
    func command(for e: NSEvent) -> Command? {
        guard let w = e.window, w.isKeyWindow, w.attachedSheet == nil, front.showsTerminals(in: w), !CommandRegistry.shared.paletteOpen else { return nil }
        let registry = CommandRegistry.shared, inTerminal = front.hasKeyFocus(in: w)
        for id in Self.ids {
            guard let c = registry.command(id), let keys = registry.shortcut(for: c), Self.matches(keys, e) else { continue }
            // a text field elsewhere (a rename, a search) keeps its keys
            if Self.inTerminalOnly.contains(id) ? !inTerminal : !inTerminal && w.firstResponder is NSText { return nil }
            return c.enabled() ? c : nil
        }
        return nil
    }

    /// Whether a key press is the shortcut. ⌘+ also matches "cmd+=", as Shift is what types + on most keyboards.
    static func matches(_ s: Shortcut, _ e: NSEvent) -> Bool {
        let f = e.modifierFlags
        guard f.contains(.command) == s.command, f.contains(.option) == s.option, f.contains(.control) == s.control else { return false }
        let keyCodes: [Character: Set<UInt16>] = ["←": [123], "→": [124], "↓": [125], "↑": [126], "↩": [36, 76]]
        if let codes = keyCodes[s.key] { return codes.contains(e.keyCode) && f.contains(.shift) == s.shift }
        guard let typed = e.charactersIgnoringModifiers?.lowercased() else { return false }
        if s.key == "=", typed == "+" { return true }
        return typed == String(s.key) && f.contains(.shift) == s.shift
    }
}
