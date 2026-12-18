import SwiftUI

/// Which small menu is open: one per property key, ⌘K's actions, and F's fields then a field's values.
enum TaskMenuKind: Hashable { case status, priority, labels, assignee, estimate, dueDate, actions, filter, filterValues(TaskField) }

/// An open menu and the tasks it acts on, taken when it opened.
struct TaskMenuState: Equatable {
    var kind: TaskMenuKind
    var ids: Set<UUID>
}

/// The entries of the board's small menus (TaskQuickMenu).
extension TasksView {
    func closeMenu() {
        menu = nil
        boardFocus = true
    }

    func menuTitle(_ m: TaskMenuState) -> String {
        let what = m.ids.count == 1 ? project.ref(m.ids.first!) : "\(m.ids.count) tasks"
        switch m.kind {
        case .status: return "Status of \(what)"
        case .priority: return "Priority of \(what)"
        case .labels: return "Labels of \(what)"
        case .assignee: return "Assign \(what)"
        case .estimate: return "Estimate of \(what)"
        case .dueDate: return "Due date of \(what)"
        case .actions: return "Actions for \(what)"
        case .filter: return "Filter by"
        case .filterValues(let f): return "Filter: \(f.title)"
        }
    }

    /// The entries of a menu, for what is typed in it: the menu keeps those whose title matches, and the typed ones.
    func menuItems(_ m: TaskMenuState, _ typed: String) -> [TaskMenuItem] {
        let ids = m.ids, tasks = project.tasks.filter { ids.contains($0.id) }
        func all(_ test: (TaskItem) -> Bool) -> Bool { !tasks.isEmpty && tasks.allSatisfy(test) }
        let text = typed.trimmingCharacters(in: .whitespaces)
        switch m.kind {
        case .status:
            return TaskStatus.allCases.map { s in TaskMenuItem(id: s.rawValue, title: s.title, checked: all { $0.status == s }) { moveTasks(ids, to: s) } }
        case .priority:
            return [TaskPriority.urgent, .high, .medium, .low, .none].map { p in
                TaskMenuItem(id: p.rawValue, title: p.title, checked: all { $0.priority == p }) { edit(ids) { $0.priority = p } }
            }
        case .labels:
            var items = project.tasks.allLabels.map { l in
                let on = all { $0.labels.contains(l) }
                return TaskMenuItem(id: l, title: l, checked: on, keepsOpen: true) { edit(ids) { t in if on { t.labels.removeAll { $0 == l } } else if !t.labels.contains(l) { t.labels.append(l) } } }
            }
            if let new = TaskText.labels(text).first, !project.tasks.allLabels.contains(where: { $0.caseInsensitiveCompare(new) == .orderedSame }) {
                items.insert(TaskMenuItem(id: "new", title: "Add label \u{201C}\(new)\u{201D}", keepsOpen: true, always: true) { edit(ids) { $0.labels.append(new) } }, at: 0)
            }
            return items
        case .assignee:
            let named: [(String?, String)] = [(nil, "No one"), (TaskItem.me, "You"), ("", "Claude, no command")]
                + (choices.commands + choices.agents).map { (Optional($0), $0) }
            let used = Set(project.tasks.compactMap(\.assignee)).subtracting(named.compactMap { $0.0 }).sorted().map { (Optional($0), TaskItem.assigneeTitle($0)) }
            var items = (named + used).map { pair in
                TaskMenuItem(id: pair.0 ?? TaskField.none, title: pair.1, checked: all { $0.assignee == pair.0 }) { edit(ids) { $0.assignee = pair.0 } }
            }
            if let name = SendWith.clean(text), !(named + used).contains(where: { $0.0 == name }) {
                items.append(TaskMenuItem(id: "typed", title: "Assign to \(SendWith.label(name))", always: true) { edit(ids) { $0.assignee = name } })
            }
            return items
        case .estimate:
            return ([Int?.none] + TaskItem.estimates.map { Optional($0) }).map { e in
                TaskMenuItem(id: "\(e ?? 0)", title: e.map { "\($0) point\($0 == 1 ? "" : "s")" } ?? "No estimate", checked: all { $0.estimate == e }) { edit(ids) { $0.estimate = e } }
            }
        case .dueDate:
            var items = TaskDue.presets().map { p in
                TaskMenuItem(id: p.title, title: p.title, detail: p.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
                             checked: all { $0.dueDate == p.date }) { edit(ids) { $0.dueDate = p.date } }
            }
            items.append(TaskMenuItem(id: "none", title: "No due date", checked: all { $0.dueDate == nil }) { edit(ids) { $0.dueDate = nil } })
            if let date = TaskDue.parse(text) {
                items.insert(TaskMenuItem(id: "typed", title: date.formatted(.dateTime.weekday(.wide).month(.wide).day().year()), always: true) {
                    edit(ids) { $0.dueDate = date }
                }, at: 0)
            }
            return items
        case .actions:
            return actionItems(m)
        case .filter:
            return TaskField.allCases.map { f in
                TaskMenuItem(id: f.rawValue, title: f.title, detail: project.board.filters[f].isEmpty ? nil : "\(project.board.filters[f].count)", keepsOpen: true) {
                    menu = TaskMenuState(kind: .filterValues(f), ids: [])
                }
            }
        case .filterValues(let f):
            return f.options(in: project).map { v in
                TaskMenuItem(id: v, title: f.title(of: v, in: project), checked: project.board.filters[f].contains(v), keepsOpen: true) {
                    project.board.filters.toggle(v, in: f)
                }
            }
        }
    }

    /// ⌘K: every command that acts on the selection, with its key, plus what a card's menu offers.
    private func actionItems(_ m: TaskMenuState) -> [TaskMenuItem] {
        let registry = CommandRegistry.shared
        let opens: [String: TaskMenuKind] = ["tasks.status": .status, "tasks.priority": .priority, "tasks.labels": .labels,
                                             "tasks.assignee": .assignee, "tasks.estimate": .estimate, "tasks.dueDate": .dueDate]
        let ids = ["tasks.status", "tasks.priority", "tasks.labels", "tasks.assignee", "tasks.estimate", "tasks.dueDate",
                   "tasks.copyId", "tasks.copyBranch", "tasks.moveRight", "tasks.moveLeft", "tasks.delete"]
        var items = ids.compactMap { id -> TaskMenuItem? in
            guard let c = registry.command(id), c.source == TaskKeys.source, enabled(id) else { return nil }
            let keys = TaskKeys.shortcut(for: c, registry.overrides)?.display
            if let kind = opens[id] {
                return TaskMenuItem(id: id, title: c.title(), detail: keys, keepsOpen: true) { menu = TaskMenuState(kind: kind, ids: m.ids) }
            }
            return TaskMenuItem(id: id, title: c.title(), detail: keys) { perform(id) }
        }
        if m.ids.count == 1, let id = m.ids.first, let t = project.tasks.task(id) {
            var first: [TaskMenuItem] = []
            if opened != id { first.append(TaskMenuItem(id: "open", title: "Open", detail: registry.command("tasks.open").flatMap { TaskKeys.shortcut(for: $0, registry.overrides) }?.display) { open(id) }) }
            if project.tasks.sendCheck(id) != .notOpen { first.append(TaskMenuItem(id: "send", title: "Send to Dev") { sendToDev(id) }) }
            if t.status == .inbox {
                first += [TaskMenuItem(id: "acceptBacklog", title: "Accept into Backlog") { project.tasks.accept(id, into: .backlog) },
                          TaskMenuItem(id: "acceptReady", title: "Accept into Ready") { project.tasks.accept(id, into: .ready) },
                          TaskMenuItem(id: "decline", title: "Decline") { project.tasks.decline(id) }]
            }
            items.insert(contentsOf: first, at: 0)
        }
        return items
    }
}
