import AppKit
import Observation

/// What is chosen in Settings, kept in settings.json next to the projects. Observable, so every view that reads a
/// `Theme` color is drawn again when the theme changes.
@Observable
final class Preferences {
    static let shared = Preferences(file: supportDir.appendingPathComponent("settings.json"))

    private struct Saved: Codable { var theme: String; var customThemes: [Palette]; var connectClaude: Bool? }
    private(set) var current = Palette.architectDark
    private(set) var custom: [Palette] = []
    /// Whether projects get our Claude Code hooks and MCP server. Changed through `Store.connectClaude`, which installs them.
    var connectClaude = true { didSet { save() } }
    /// Shows the welcome wizard. Not saved.
    var welcome = false
    @ObservationIgnored private let file: URL

    init(file: URL) {
        self.file = file
        guard let data = try? Data(contentsOf: file) else { return }
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data) else {
            // Broken, probably by a hand edit. Put aside, because the next change would write over it.
            let aside = file.appendingPathExtension("broken")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            return
        }
        custom = saved.customThemes
        current = (Palette.builtIn + custom).first { $0.id == saved.theme } ?? current
        _connectClaude = saved.connectClaude ?? true
    }

    func isCustom(_ id: String) -> Bool { custom.contains { $0.id == id } }

    func select(_ palette: Palette) {
        current = palette
        applyAppearance()
        save()
    }

    /// Adds a custom theme that starts as a copy of the current one, and selects it.
    func duplicate() {
        var copy = current
        copy.id = UUID().uuidString
        copy.name += " copy"
        custom.append(copy)
        select(copy)
    }

    /// Changes the current theme, when it is a custom one.
    func edit(_ change: (inout Palette) -> Void) {
        guard let i = custom.firstIndex(where: { $0.id == current.id }) else { return }
        change(&custom[i])
        select(custom[i])
    }

    /// Deletes the current theme, when it is a custom one.
    func deleteCurrent() {
        guard isCustom(current.id) else { return }
        custom.removeAll { $0.id == current.id }
        select(current.dark ? .architectDark : .architectLight)
    }

    /// Menus, alerts, system controls and web pages follow the app's appearance.
    func applyAppearance() {
        NSApp?.appearance = NSAppearance(named: current.dark ? .darkAqua : .aqua)
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(Saved(theme: current.id, customThemes: custom, connectClaude: connectClaude)).write(to: file, options: .atomic)
    }
}
