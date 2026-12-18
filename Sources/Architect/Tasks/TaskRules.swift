import Foundation

/// Ids, relations, sub-tasks, triage and "Send to dev", as pure functions so the self-test covers them. Modeled on
/// Linear: a project is a team with a key, a task is an issue numbered within it.
extension Project {
    /// The first three letters of the name, upper-cased, accents dropped, ASCII letters only; "TSK" when the name
    /// has fewer than two.
    static func defaultKey(for name: String) -> String {
        cleanKey(String(name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isASCII && $0.isLetter }.prefix(3))) ?? "TSK"
    }

    /// A typed key: two to five ASCII letters, upper-cased; nil for anything else.
    static func cleanKey(_ text: String) -> String? {
        let k = text.trimmingCharacters(in: .whitespaces).uppercased()
        return k.range(of: "^[A-Z]{2,5}$", options: .regularExpression) == nil ? nil : k
    }

    var taskKey: String { key ?? Self.defaultKey(for: name) }

    /// "ARC-12". A task the store has not numbered yet (a draft) shows only the key.
    func ref(_ task: TaskItem) -> String { task.number.map { "\(taskKey)-\($0)" } ?? taskKey }
    func ref(_ id: UUID) -> String { tasks.first { $0.id == id }.map(ref) ?? "a deleted task" }

    /// Gives the project its key and every task without a number the next one, in the order of the board. Numbers
    /// count on from the highest ever given, so a deleted task's number never comes back.
    mutating func assignNumbers() {
        if key == nil { key = Self.defaultKey(for: name) }
        var last = Swift.max(lastNumber ?? 0, tasks.compactMap(\.number).max() ?? 0)
        for i in tasks.indices where tasks[i].number == nil {
            last += 1
            tasks[i].number = last
        }
        if lastNumber != last { lastNumber = last }
    }

    enum Lookup: Equatable { case found(Int), missing, ambiguous }

    /// The task an agent names: by its id ("ARC-12", any case) or by the start of its uuid, as list_tasks used to show.
    func lookup(_ text: String) -> Lookup {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty else { return .missing }
        let prefix = taskKey.lowercased() + "-"
        if t.hasPrefix(prefix), let n = Int(t.dropFirst(prefix.count)) {
            return tasks.firstIndex { $0.number == n }.map(Lookup.found) ?? .missing
        }
        let hits = tasks.indices.filter { tasks[$0].id.uuidString.lowercased().hasPrefix(t) }
        return hits.count == 1 ? .found(hits[0]) : hits.isEmpty ? .missing : .ambiguous
    }
}

/// A relation as one task sees it: stored ones read forwards, and those stored on the other task read backwards.
enum TaskLinkKind: String, CaseIterable, Identifiable {
    case blocks, blockedBy, related, duplicateOf, duplicatedBy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blocks: "Blocks"
        case .blockedBy: "Blocked by"
        case .related: "Related"
        case .duplicateOf: "Duplicate of"
        case .duplicatedBy: "Duplicated by"
        }
    }
}

/// What "Send to dev" may do with a task.
enum SendCheck: Equatable {
    case ok
    /// Allowed after the owner confirms: these open tasks block it.
    case blocked([UUID])
    /// Already started, finished or canceled.
    case notOpen
}

extension Array where Element == TaskItem {
    func task(_ id: UUID) -> TaskItem? { first { $0.id == id } }

    /// Every task that blocks this one, open or not.
    func blockers(of id: UUID) -> [TaskItem] {
        filter { $0.relations.contains(TaskRelation(kind: .blocks, task: id)) }
    }

    /// Blocked while any task that blocks it is neither done nor canceled. Only direct blockers count: an open
    /// blocker is enough, so a cycle of blockers needs no walk and leaves every task in it blocked.
    func isBlocked(_ id: UUID) -> Bool { blockers(of: id).contains { !$0.status.isClosed } }

    func openBlockers(of id: UUID) -> [TaskItem] { blockers(of: id).filter { !$0.status.isClosed } }

    /// Every relation of a task, from both sides, in board order.
    func links(of id: UUID) -> [(kind: TaskLinkKind, task: TaskItem)] {
        guard let me = task(id) else { return [] }
        var out: [(kind: TaskLinkKind, task: TaskItem)] = []
        for r in me.relations {
            guard let other = task(r.task) else { continue }
            out.append((r.kind == .blocks ? .blocks : r.kind == .related ? .related : .duplicateOf, other))
        }
        for other in self where other.id != id {
            for r in other.relations where r.task == id {
                out.append((r.kind == .blocks ? .blockedBy : r.kind == .related ? .related : .duplicatedBy, other))
            }
        }
        return out
    }

    func subtasks(of id: UUID) -> [TaskItem] { filter { $0.parent == id } }

    func openSubtasks(of id: UUID) -> [TaskItem] { subtasks(of: id).filter { !$0.status.isClosed } }

    /// "2/5" on a parent: done sub-tasks of those not canceled. Nil without sub-tasks.
    func progress(of id: UUID) -> (done: Int, total: Int)? {
        let subs = subtasks(of: id)
        guard !subs.isEmpty else { return nil }
        let counted = subs.filter { $0.status != .canceled }
        return (counted.filter { $0.status == .done }.count, counted.count)
    }

    /// The task's parent, its parent, and so on. Stops at a loop, which a hand-edited file could hold.
    func ancestors(of id: UUID) -> [UUID] {
        var out: [UUID] = [], seen: Set<UUID> = [id], at = task(id)?.parent
        while let p = at, seen.insert(p).inserted {
            out.append(p)
            at = task(p)?.parent
        }
        return out
    }

    /// A task cannot be its own parent or a sub-task of one of its own sub-tasks. Nil (no parent) always can.
    func canSetParent(_ parent: UUID?, of child: UUID) -> Bool {
        guard let parent else { return true }
        return parent != child && task(parent) != nil && !ancestors(of: parent).contains(child)
    }

    /// The tasks among `ids` with open sub-tasks that are not among `ids` too: moving them to done asks first.
    func closingWithOpenSubtasks(_ ids: Set<UUID>) -> [UUID] {
        filter { ids.contains($0.id) && openSubtasks(of: $0.id).contains { !ids.contains($0.id) } }.map(\.id)
    }

    func sendCheck(_ id: UUID) -> SendCheck {
        guard let t = task(id), [.inbox, .backlog, .ready].contains(t.status) else { return .notOpen }
        let open = openBlockers(of: id).map(\.id)
        return open.isEmpty ? .ok : .blocked(open)
    }

    // MARK: changes, each recorded in the activity by the store

    mutating func set(_ id: UUID, _ change: (inout TaskItem) -> Void) {
        if let i = firstIndex(where: { $0.id == id }) { change(&self[i]) }
    }

    /// Triage: takes a task from "From agents" into the backlog or ready.
    mutating func accept(_ id: UUID, into status: TaskStatus = .backlog) {
        set(id) { if $0.status == .inbox { $0.status = status } }
    }

    /// Triage: cancels it. The reason, if any, follows as a comment.
    mutating func decline(_ id: UUID, reason: String = "", by who: String = "you", at now: Date = Date()) {
        set(id) {
            $0.status = .canceled
            let r = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            if !r.isEmpty { $0.activity.append(TaskActivity(date: now, who: who, what: "commented", comment: r)) }
        }
    }

    /// Cancels `id` as a duplicate of `other`, linked to it. False when that would link a task to itself.
    @discardableResult
    mutating func markDuplicate(_ id: UUID, of other: UUID) -> Bool { relate(id, .duplicateOf, other) }

    /// Links two tasks, stored once on the side the relation starts from; any earlier link between the two goes.
    /// "Duplicate of" also cancels the duplicate. False for a task and itself, or an unknown task.
    @discardableResult
    mutating func relate(_ id: UUID, _ kind: TaskLinkKind, _ other: UUID) -> Bool {
        guard id != other, task(id) != nil, task(other) != nil else { return false }
        unrelate(id, other)
        switch kind {
        case .blocks: set(id) { $0.relations.append(TaskRelation(kind: .blocks, task: other)) }
        case .blockedBy: set(other) { $0.relations.append(TaskRelation(kind: .blocks, task: id)) }
        case .related: set(id) { $0.relations.append(TaskRelation(kind: .related, task: other)) }
        case .duplicateOf: set(id) { $0.relations.append(TaskRelation(kind: .duplicate, task: other)); $0.status = .canceled }
        case .duplicatedBy: set(other) { $0.relations.append(TaskRelation(kind: .duplicate, task: id)); $0.status = .canceled }
        }
        return true
    }

    mutating func unrelate(_ id: UUID, _ other: UUID) {
        set(id) { $0.relations.removeAll { $0.task == other } }
        set(other) { $0.relations.removeAll { $0.task == id } }
    }

    /// Deletes tasks, and the links to them; their sub-tasks stay, without a parent.
    mutating func delete(_ ids: Set<UUID>) {
        removeAll { ids.contains($0.id) }
        for i in indices {
            if let p = self[i].parent, ids.contains(p) { self[i].parent = nil }
            if self[i].relations.contains(where: { ids.contains($0.task) }) { self[i].relations.removeAll { ids.contains($0.task) } }
        }
    }
}

extension TaskItem {
    /// Who it is assigned to, as a person reads it.
    static func assigneeTitle(_ a: String?) -> String {
        guard let a else { return "No one" }
        return a == me ? "You" : SendWith.label(a)
    }

    /// Days from the start of today to the due date: negative when overdue.
    func daysUntilDue(from now: Date = Date(), calendar: Calendar = .current) -> Int? {
        dueDate.flatMap { calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: $0)).day }
    }
}
