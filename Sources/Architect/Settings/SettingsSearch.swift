import Foundation

/// What a section shows, and what a search finds across all of them. Pure, so the self-test can check it.
enum SettingsSearch {
    struct Group: Identifiable {
        let section: SettingsSection
        let settings: [Setting]
        let panes: [SettingsPane]
        var id: String { section.id }
    }

    /// The generated rows of a section: its declarations, less the ones a pane edits itself.
    static func rows(in section: String, of declarations: [Setting], hidden: Set<String>) -> [Setting] {
        declarations.filter { SettingsSection.id(for: $0.section) == section && !hidden.contains($0.key) }
    }

    /// Every word of the query, in any order and case, is in one of the texts.
    static func matches(_ query: String, _ texts: String...) -> Bool {
        let all = texts.joined(separator: " ").lowercased()
        return query.lowercased().split(whereSeparator: \.isWhitespace).allSatisfy { all.contains($0) }
    }

    /// Settings found by title, description or key, and panes by title or keywords, grouped by section in window order.
    /// Sections with nothing found are left out.
    static func results(_ query: String, sections: [SettingsSection], declarations: [Setting], panes: [SettingsPane], hidden: Set<String>) -> [Group] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return sections.compactMap { section in
            let settings = rows(in: section.id, of: declarations, hidden: hidden).filter { matches(query, $0.title, $0.detail, $0.key) }
            let found = panes.filter { $0.section == section.id && !$0.pinned && matches(query, $0.title, $0.keywords, section.title) }
            return settings.isEmpty && found.isEmpty ? nil : Group(section: section, settings: settings, panes: found)
        }
    }
}
