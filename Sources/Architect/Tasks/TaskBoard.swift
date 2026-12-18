import Foundation

/// The board's rules, kept apart from the views so they can be tested: the order of the store's array is the order
/// on the board, so a move is a removal and a re-insertion.
extension Array where Element == TaskItem {
    /// Moves the tasks with these ids into `status`, keeping their relative order, so they land together before the
    /// task `before` (which stays where it is), or at the end of the column when that is nil or not found.
    mutating func move(_ ids: Set<UUID>, to status: TaskStatus, before: UUID? = nil) {
        guard before.map({ !ids.contains($0) }) ?? true else { return }
        var moved = filter { ids.contains($0.id) }
        guard !moved.isEmpty else { return }
        for i in moved.indices { moved[i].status = status }
        removeAll { ids.contains($0.id) }
        let at: Int
        if let before, let i = firstIndex(where: { $0.id == before }) {
            at = i
        } else {
            at = (lastIndex { $0.status == status }).map { $0 + 1 } ?? count
        }
        insert(contentsOf: moved, at: at)
    }

    /// Every label in use, sorted, for the sheet and the filter menu.
    var allLabels: [String] { Set(flatMap(\.labels)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } }
}

struct TaskFilter: Equatable {
    var query = ""
    var label: String?
    var priority: TaskPriority?

    var isActive: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty || label != nil || priority != nil }

    /// The search matches title, description and labels. The board narrows it with its filter chips (TaskFilters);
    /// `label` and `priority` are from before those, kept for the board test.
    func matches(_ task: TaskItem) -> Bool { matches(task, id: "") }

    /// Also matches the task's id, "ARC-12".
    func matches(_ task: TaskItem, id: String) -> Bool {
        if let label, !task.labels.contains(label) { return false }
        if let priority, task.priority != priority { return false }
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        return ([id, task.title, task.detail ?? ""] + task.labels).contains { $0.localizedCaseInsensitiveContains(q) }
    }
}

enum TaskText {
    /// Labels typed as "a, b, c": trimmed, no empties, no repeats (case aside).
    static func labels(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// The first `limit` characters, cut at a word boundary with an ellipsis. ponytail: one word longer than the
    /// limit is cut inside it, as there is nowhere else to cut.
    static func preview(_ text: String, limit: Int = 160) -> String {
        guard text.count > limit else { return text }
        let head = text.prefix(limit)
        let next = text[text.index(text.startIndex, offsetBy: limit)]
        var cut = Substring(head)
        if !next.isWhitespace, let space = head.lastIndex(where: \.isWhitespace) { cut = head[..<space] }
        return cut.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// Markdown with the line breaks kept; text that does not parse is shown as it is.
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
