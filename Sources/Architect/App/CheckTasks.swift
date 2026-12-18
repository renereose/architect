import Foundation

extension Check {
    /// Board order, move into a column at an index, old and new JSON, filter, multi-select move, preview cut.
    static func board() -> String? {
        func t(_ title: String, _ status: TaskStatus) -> TaskItem { TaskItem(title: title, status: status) }
        func col(_ tasks: [TaskItem], _ s: TaskStatus) -> [String] { tasks.filter { $0.status == s }.map(\.title) }
        var tasks = [t("a", .ready), t("b", .ready), t("c", .ready), t("x", .dev), t("y", .dev)]
        let id = { (n: String) in tasks.first { $0.title == n }!.id }
        tasks.move([id("c")], to: .ready, before: id("a"))
        guard col(tasks, .ready) == ["c", "a", "b"] else { return "reorder in a column: \(col(tasks, .ready))" }
        tasks.move([id("a")], to: .ready)
        guard col(tasks, .ready) == ["c", "b", "a"] else { return "move to the end: \(col(tasks, .ready))" }
        tasks.move([id("b")], to: .dev, before: id("y"))
        guard col(tasks, .dev) == ["x", "b", "y"], col(tasks, .ready) == ["c", "a"] else { return "move into another column at an index" }
        tasks.move([id("a")], to: .done)
        guard col(tasks, .done) == ["a"] else { return "move into an empty column" }
        // several at once keep their relative order, however they were asked for
        tasks.move([id("y"), id("x")], to: .review)
        guard col(tasks, .review) == ["x", "y"] else { return "multi move order: \(col(tasks, .review))" }
        tasks.move([id("b"), id("c")], to: .done, before: id("a"))
        guard col(tasks, .done) == ["c", "b", "a"] else { return "multi move before: \(col(tasks, .done))" }

        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let old = #"{"id":"6F1A4B7E-0000-4000-8000-000000000001","title":"old","status":"dev","source":"Added by you","createdAt":"2025-01-01T00:00:00Z"}"#
        guard let o = try? dec.decode(TaskItem.self, from: Data(old.utf8)), o.priority == .none, o.labels.isEmpty, o.status == .dev else { return "an old task did not decode" }
        var n = t("new", .ready); n.priority = .urgent; n.labels = ["ui", "bug"]
        guard let data = try? enc.encode(n), let back = try? dec.decode(TaskItem.self, from: data), back.priority == .urgent, back.labels == ["ui", "bug"],
              back.id == n.id else { return "a new task did not round-trip" }

        var a = t("Fix login", .ready); a.detail = "the Token expires"; a.labels = ["auth"]; a.priority = .high
        let b = t("Docs", .ready)
        func hits(_ f: TaskFilter) -> [String] { [a, b].filter(f.matches).map(\.title) }
        guard hits(TaskFilter(query: "login")) == ["Fix login"], hits(TaskFilter(query: "token")) == ["Fix login"],
              hits(TaskFilter(query: "AUTH")) == ["Fix login"], hits(TaskFilter(query: "")) == ["Fix login", "Docs"] else { return "filter text" }
        guard hits(TaskFilter(query: "o", priority: .high)) == ["Fix login"], hits(TaskFilter(query: "o", priority: .low)).isEmpty,
              hits(TaskFilter(label: "auth", priority: .high)) == ["Fix login"], hits(TaskFilter(query: "docs", label: "auth")).isEmpty else { return "filter combination" }

        let text = "one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen"
        for limit in 1...text.count {
            let cut = TaskText.preview(text, limit: limit)
            guard cut.hasSuffix("…") || cut == text else { return "no ellipsis at \(limit)" }
            let words = cut.dropLast(cut.hasSuffix("…") ? 1 : 0).split(separator: " ")
            if let last = words.last, !text.split(separator: " ").contains(last) && limit > 5 { return "cut inside a word at \(limit): \(cut)" }
        }
        return TaskText.labels(" a, b ,A,,c ") == ["a", "b", "c"] ? nil : "label parsing"
    }
}
