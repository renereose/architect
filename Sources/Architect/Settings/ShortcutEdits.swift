import AppKit

/// The rules of the shortcut editor, apart from its view so the self-test can check them. `overrides` is the `keys`
/// setting: command id to shortcut text, "" for none, and only for commands that differ from their own shortcut.
enum ShortcutEdits {
    /// A command's shortcut with these overrides.
    static func effective(_ c: Command, _ overrides: [String: String]) -> Shortcut? {
        guard let text = overrides[c.id] else { return c.shortcut }
        return c.allowsBareKey ? Shortcut.allowingBareKey(text) : Shortcut(text)
    }

    /// The other command of the same source that has this shortcut now.
    static func conflict(_ s: Shortcut, for id: String, in commands: [Command], overrides: [String: String]) -> Command? {
        let source = commands.first { $0.id == id }?.source
        return commands.first { $0.id != id && $0.source == source && effective($0, overrides) == s }
    }

    /// The overrides after giving `id` the shortcut `s` (nil: none). With `taking`, the command that had `s` is left
    /// with none; without, a conflict stays for the caller to ask about first.
    static func assign(_ s: Shortcut?, to id: String, in commands: [Command], overrides: [String: String], taking: Bool) -> [String: String] {
        var o = overrides
        if taking, let s, let other = conflict(s, for: id, in: commands, overrides: o) { o[other.id] = other.shortcut == nil ? nil : "" }
        if let c = commands.first(where: { $0.id == id }) { o[id] = s == c.shortcut ? nil : (s?.text ?? "") }
        return o
    }

    /// Shortcuts that the system or the standard menus keep, by what they do.
    static let reserved: [String: String] = [
        "cmd+q": "Quit", "cmd+h": "Hide", "alt+cmd+h": "Hide Others", "cmd+m": "Minimize", "cmd+,": "Settings",
        "cmd+c": "Copy", "cmd+v": "Paste", "cmd+x": "Cut", "cmd+z": "Undo", "shift+cmd+z": "Redo", "cmd+a": "Select All", "cmd+`": "Cycle Windows",
    ]

    /// The shortcut of a key press: the key as typed without Shift, and the modifiers. Nil for a key that cannot be
    /// written as a shortcut (arrows, Return, +) or a press without Command, Option or Control.
    static func shortcut(key: String?, modifiers: NSEvent.ModifierFlags) -> Shortcut? {
        guard let key = key?.lowercased(), key.count == 1, let c = key.unicodeScalars.first, (0x21...0x7E).contains(c.value), key != "+" else { return nil }
        var words: [String] = []
        if modifiers.contains(.control) { words.append("ctrl") }
        if modifiers.contains(.option) { words.append("alt") }
        if modifiers.contains(.shift) { words.append("shift") }
        if modifiers.contains(.command) { words.append("cmd") }
        return Shortcut((words + [key]).joined(separator: "+"))
    }

    /// With `allowingBare`, also a bare key or Shift and a key, which only task commands may have.
    static func shortcut(key: String?, modifiers: NSEvent.ModifierFlags, allowingBare: Bool) -> Shortcut? {
        allowingBare ? TaskKeys.shortcut(key: key, modifiers: modifiers) : shortcut(key: key, modifiers: modifiers)
    }

    static func shortcut(_ event: NSEvent, allowingBare: Bool = false) -> Shortcut? {
        shortcut(key: event.characters(byApplyingModifiers: []), modifiers: event.modifierFlags.intersection(.deviceIndependentFlagsMask), allowingBare: allowingBare)
    }

    /// Held modifiers as the menus show them, for the recorder while no key is down yet.
    static func symbols(_ m: NSEvent.ModifierFlags) -> String {
        (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "") + (m.contains(.shift) ? "⇧" : "") + (m.contains(.command) ? "⌘" : "")
    }
}
