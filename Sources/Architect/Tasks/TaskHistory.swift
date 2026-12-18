import Foundation

/// The activity of tasks, written by comparing a project before and after a change (see Store.projects), so every
/// way of changing a task, a view, a drag or an agent's tool call, is recorded the same way.
extension Project {
    /// Numbers new tasks, gives a task without history its "created" line, adds a line for each changed field and
    /// relation (on both tasks of a relation), and sets `updatedAt` of every task that changed. `old` is nil for a
    /// project that was not there before, as on loading.
    mutating func record(since old: Project?, by who: String, at now: Date = Date()) {
        assignNumbers()
        // The terminal working on a task is shown only while it is in dev.
        for i in tasks.indices where tasks[i].session != nil && tasks[i].status != .dev { tasks[i].session = nil }
        let before = Dictionary((old?.tasks ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var other: [UUID: [String]] = [:]  // lines for the far side of a relation
        var lines: [UUID: [String]] = [:]
        for t in tasks {
            guard let o = before[t.id] else {
                if t.activity.isEmpty { lines[t.id] = ["created"] }
                continue
            }
            var changed = t, same = o
            changed.updatedAt = .distantPast; same.updatedAt = .distantPast
            guard changed != same else { continue }
            lines[t.id] = changes(o, t)
            let added = t.relations.filter { !o.relations.contains($0) }, removed = o.relations.filter { !t.relations.contains($0) }
            for r in added {
                other[r.task, default: []].append(r.kind == .blocks ? "marked as blocked by \(ref(t))"
                                                  : r.kind == .related ? "related to \(ref(t))" : "marked \(ref(t)) as a duplicate of this")
            }
            for r in removed where !added.contains(where: { $0.task == r.task }) { other[r.task, default: []].append("removed the link to \(ref(t))") }
        }
        for i in tasks.indices {
            let id = tasks[i].id, new = (lines[id] ?? []) + (other[id] ?? [])
            if lines[id] != nil || other[id] != nil, before[id] != nil { tasks[i].updatedAt = now }
            defer { if tasks[i].activity.count > TaskActivity.cap { tasks[i].activity.removeFirst(tasks[i].activity.count - TaskActivity.cap) } }
            guard !new.isEmpty else { continue }
            // Lines go before entries the change added itself, such as a decline's reason.
            var at = Swift.min(before[id]?.activity.count ?? 0, tasks[i].activity.count)
            for what in new {
                let creator = what == "created" ? Self.creator(tasks[i], who) : who
                let date = what == "created" ? tasks[i].createdAt : now
                if at > 0, at == tasks[i].activity.count, let last = tasks[i].activity.last, last.who == creator, last.what == what,
                   last.comment == nil, now.timeIntervalSince(last.date) < 600 {
                    tasks[i].activity[at - 1].date = date  // the same edit again, as when typing in steps
                    continue
                }
                tasks[i].activity.insert(TaskActivity(date: date, who: creator, what: what), at: at)
                at += 1
            }
        }
    }

    /// Who made a task: the one changing the board now, or for a task that came with no history (an older file, a
    /// hook) whoever its source names.
    static func creator(_ t: TaskItem, _ who: String) -> String {
        guard who == "you" else { return who }
        return t.source.hasPrefix("From ") ? String(t.source.dropFirst(5)) : "you"
    }

    /// One line per field that differs, in words. A relation stored on another task is told by that task's change.
    func changes(_ o: TaskItem, _ t: TaskItem) -> [String] {
        var out: [String] = []
        if o.title != t.title { out.append("renamed to \u{201C}\(t.title)\u{201D}") }
        if o.detail != t.detail { out.append(t.detail == nil ? "removed the description" : o.detail == nil ? "added a description" : "edited the description") }
        let duplicated = t.relations.contains { $0.kind == .duplicate && !o.relations.contains($0) }
        if o.status != t.status {
            if o.status == .inbox && t.status == .canceled {
                if !duplicated { out.append("declined") }
            } else if o.status == .inbox && !t.status.isClosed {
                out.append("accepted into \(t.status.title)")
            } else {
                out.append("moved from \(o.status.title) to \(t.status.title)")
            }
        }
        if o.priority != t.priority { out.append(t.priority == .none ? "removed the priority" : "set priority to \(t.priority.title)") }
        let addedLabels = t.labels.filter { !o.labels.contains($0) }, removedLabels = o.labels.filter { !t.labels.contains($0) }
        if !addedLabels.isEmpty { out.append("added label \(addedLabels.joined(separator: ", "))") }
        if !removedLabels.isEmpty { out.append("removed label \(removedLabels.joined(separator: ", "))") }
        if o.assignee != t.assignee {
            out.append(t.assignee == nil ? "unassigned it" : "assigned it to \(t.assignee == TaskItem.me ? "you" : TaskItem.assigneeTitle(t.assignee))")
        }
        if o.estimate != t.estimate { out.append(t.estimate.map { "set estimate to \($0) point\($0 == 1 ? "" : "s")" } ?? "removed the estimate") }
        if o.dueDate != t.dueDate {
            out.append(t.dueDate.map { "set due date to \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? "removed the due date")
        }
        if o.parent != t.parent { out.append(t.parent.map { "made it a sub-task of \(ref($0))" } ?? "removed it from \(o.parent.map(ref) ?? "its parent")") }
        for r in t.relations where !o.relations.contains(r) {
            switch r.kind {
            case .blocks: out.append("marked as blocking \(ref(r.task))")
            case .related: out.append("related to \(ref(r.task))")
            case .duplicate: out.append("marked as duplicate of \(ref(r.task))")
            }
        }
        for r in o.relations where !t.relations.contains(where: { $0.task == r.task }) { out.append("removed the link to \(ref(r.task))") }
        if o.milestone != t.milestone { out.append(t.milestone == nil ? "removed the milestone" : "changed the milestone") }
        if o.cycle != t.cycle { out.append(t.cycle == nil ? "removed the cycle" : "changed the cycle") }
        return out
    }
}
