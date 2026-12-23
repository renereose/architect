import Foundation

/// What comes back when the terminals ended with the daemon (Quit and Stop All Terminals, a crash, a restart of the
/// Mac): every terminal in the sidebar's order, and each project's panes. `Terminals` keeps it in step with the
/// daemon's list, in `terminals.json`.
struct SavedTerminals: Codable, Equatable {
    struct Terminal: Codable, Equatable, Identifiable {
        var id: String
        var project: String
        /// The shell's folder when last seen.
        var folder: String
        /// The name the owner gave it.
        var name: String?
    }

    var terminals: [Terminal] = []
    /// As `Terminals.panes`.
    var panes: [String: PaneNode] = [:]

    /// `of`: which computer's, "" for this Mac's.
    private static func file(_ of: String) -> URL { supportDir.appendingPathComponent("terminals\(of).json") }

    static func load(_ of: String = "") -> SavedTerminals {
        (try? JSONDecoder().decode(SavedTerminals.self, from: Data(contentsOf: file(of)))) ?? SavedTerminals()
    }

    func save(_ of: String = "") {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: Self.file(of), options: .atomic)
    }
}
