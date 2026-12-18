import Foundation

/// The rules of the board's views, apart from the views so the self-test covers them: values of a field, filters,
/// the completed window, order, groups, and where the arrow keys go.
extension TaskField {
    /// A task's values for this field: one, or each of its labels; `TaskField.none` when it has none.
    func values(of t: TaskItem, in tasks: [TaskItem]) -> [String] {
        switch self {
        case .status: [t.status.rawValue]
        case .priority: [t.priority.rawValue]
        case .assignee: [t.assignee ?? Self.none]
        case .label: t.labels.isEmpty ? [Self.none] : t.labels
        case .cycle: [t.cycle?.uuidString ?? Self.none]
        case .milestone: [t.milestone?.uuidString ?? Self.none]
        case .blocked: [tasks.isBlocked(t.id) ? "yes" : "no"]
        case .agent: [t.byAgent ? "yes" : "no"]
        }
    }

    /// Every value it can have in the project, in the order of groups and menus; "none" last.
    func options(in p: Project) -> [String] {
        switch self {
        case .status: TaskStatus.allCases.map(\.rawValue)
        case .priority: [TaskPriority.urgent, .high, .medium, .low, .none].map(\.rawValue)
        case .assignee: [TaskItem.me] + Set(p.tasks.compactMap(\.assignee)).subtracting([TaskItem.me]).sorted() + [Self.none]
        case .label: p.tasks.allLabels + [Self.none]
        case .cycle: (p.cycles ?? []).map(\.id.uuidString) + [Self.none]
        case .milestone: (p.milestones ?? []).map(\.id.uuidString) + [Self.none]
        case .blocked, .agent: ["yes", "no"]
        }
    }

    func title(of value: String, in p: Project) -> String {
        switch self {
        case .status: TaskStatus(rawValue: value)?.title ?? value
        case .priority: TaskPriority(rawValue: value)?.title ?? value
        case .assignee: value == Self.none ? "No assignee" : TaskItem.assigneeTitle(value)
        case .label: value == Self.none ? "No label" : value
        case .cycle: value == Self.none ? "No cycle" : p.cycles?.first { $0.id.uuidString == value }?.name ?? "Removed cycle"
        case .milestone: value == Self.none ? "No milestone" : p.milestones?.first { $0.id.uuidString == value }?.name ?? "Removed milestone"
        case .blocked: value == "yes" ? "Blocked" : "Not blocked"
        case .agent: value == "yes" ? "Filed by an agent" : "Added by you"
        }
    }

    /// Gives a task this value, as a drop into its group or a new task in it does. A label is added; "No label" clears them.
    func apply(_ value: String, to t: inout TaskItem) {
        let id = value == Self.none ? nil : UUID(uuidString: value)
        switch self {
        case .status: if let s = TaskStatus(rawValue: value) { t.status = s }
        case .priority: if let p = TaskPriority(rawValue: value) { t.priority = p }
        case .assignee: t.assignee = value == Self.none ? nil : value
        case .label: if value == Self.none { t.labels = [] } else if !t.labels.contains(value) { t.labels.append(value) }
        case .cycle: t.cycle = id
        case .milestone: t.milestone = id
        case .blocked, .agent: break
        }
    }
}

extension TaskItem {
    /// Filed by an agent (a hook, a plan, the MCP server) rather than added by the owner.
    var byAgent: Bool { !source.hasPrefix("Added by") }

    /// When it was last moved to done or canceled, from its activity; `updatedAt` for a task with no such line.
    var closedAt: Date {
        activity.last { $0.what.hasPrefix("moved from") || $0.what == "declined" || $0.what.hasPrefix("marked as duplicate") }?.date ?? updatedAt
    }
}

extension TaskFilters {
    func matches(_ t: TaskItem, in tasks: [TaskItem]) -> Bool {
        values.allSatisfy { key, kept in
            guard let field = TaskField(rawValue: key), !kept.isEmpty else { return true }
            return field.values(of: t, in: tasks).contains(where: kept.contains)
        }
    }
}

extension TaskCompleted {
    /// Whether a task shows: open ones always, closed ones by when they were closed.
    func shows(_ t: TaskItem, now: Date) -> Bool {
        guard t.status.isClosed else { return true }
        switch self {
        case .none: return false
        case .day: return now.timeIntervalSince(t.closedAt) <= 86_400
        case .week: return now.timeIntervalSince(t.closedAt) <= 7 * 86_400
        case .all: return true
        }
    }
}

extension TaskOrder {
    /// Stable: equal tasks keep the manual order. Newest first for dates, no due date last, urgent first.
    func sorted(_ tasks: [TaskItem]) -> [TaskItem] {
        let rank: [TaskPriority: Int] = [.urgent: 0, .high: 1, .medium: 2, .low: 3, .none: 4]
        func before(_ a: TaskItem, _ b: TaskItem) -> Bool? {
            switch self {
            case .manual: return nil
            case .priority: return rank[a.priority] == rank[b.priority] ? nil : rank[a.priority]! < rank[b.priority]!
            case .created: return a.createdAt == b.createdAt ? nil : a.createdAt > b.createdAt
            case .updated: return a.updatedAt == b.updatedAt ? nil : a.updatedAt > b.updatedAt
            case .due: return a.dueDate == b.dueDate ? nil : (a.dueDate ?? .distantFuture) < (b.dueDate ?? .distantFuture)
            }
        }
        guard self != .manual else { return tasks }
        return tasks.enumerated().sorted { before($0.element, $1.element) ?? ($0.offset < $1.offset) }.map(\.element)
    }
}

/// The tasks with one value of a field, and with a second level, its sub-groups.
struct TaskGroup: Identifiable, Equatable {
    var field: TaskField
    var value: String
    var title: String
    var tasks: [TaskItem]
    var subgroups: [TaskGroup] = []

    var id: String { field.rawValue + ":" + value }
}

extension Project {
    /// What the board shows: the tasks that pass the filters, the search and the display options, in order, grouped.
    /// Empty groups show when asked, except values the filters leave out and Canceled while it is hidden.
    func arranged(_ filters: TaskFilters, search: TaskFilter = TaskFilter(), options o: TaskViewOptions, now: Date = Date()) -> [TaskGroup] {
        let shown = o.order.sorted(tasks.filter { t in
            (o.showCanceled || t.status != .canceled) && o.completed.shows(t, now: now) && filters.matches(t, in: tasks) && search.matches(t, id: ref(t))
        })
        var hidden = Set<String>()
        if o.group == .status && !o.showCanceled { hidden.insert(TaskStatus.canceled.rawValue) }
        let groups = groups(shown, by: o.group, empty: o.showEmptyGroups, kept: filters[o.group], hidden: hidden)
        guard let sub = o.subgroup, sub != o.group else { return groups }
        return groups.map { g in
            var g = g
            g.subgroups = self.groups(g.tasks, by: sub)
            return g
        }
    }

    /// The board's swimlanes: the second level over every task shown, without empty ones.
    func lanes(_ groups: [TaskGroup], by field: TaskField?) -> [TaskGroup] {
        guard let field, field != groups.first?.field else { return [] }
        var seen = Set<UUID>()
        return self.groups(groups.flatMap(\.tasks).filter { seen.insert($0.id).inserted }, by: field)
    }

    func groups(_ list: [TaskItem], by field: TaskField, empty: Bool = false, kept: [String] = [], hidden: Set<String> = []) -> [TaskGroup] {
        let values = list.map { field.values(of: $0, in: tasks) }
        var order = field.options(in: self).filter { (kept.isEmpty || kept.contains($0)) && !hidden.contains($0) }
        // a value no longer in the project (a removed cycle), before "none"
        for v in values.joined() where !order.contains(v) && (kept.isEmpty || kept.contains(v)) && !hidden.contains(v) {
            order.insert(v, at: max(order.count - 1, 0))
        }
        return order.compactMap { v in
            let members = list.indices.filter { values[$0].contains(v) }.map { list[$0] }
            return members.isEmpty && !empty ? nil : TaskGroup(field: field, value: v, title: field.title(of: v, in: self), tasks: members)
        }
    }

    /// "arc-12-fix-the-login-page", as Linear names a task's branch: its id and the first words of its title.
    func branchName(_ t: TaskItem) -> String {
        let words = t.title.folding(options: .diacriticInsensitive, locale: nil).lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        var slug = ""
        for w in words {
            guard slug.count + w.count < 40 else { break }
            slug += (slug.isEmpty ? "" : "-") + w
        }
        return [ref(t).lowercased(), slug].filter { !$0.isEmpty }.joined(separator: "-")
    }
}

/// The cell of a column in a swimlane.
func taskCell(_ column: TaskGroup, _ lane: TaskGroup?) -> [TaskItem] {
    guard let lane else { return column.tasks }
    let ids = Set(lane.tasks.map(\.id))
    return column.tasks.filter { ids.contains($0.id) }
}

/// Where the arrow keys go. `columns` side by side, each read top to bottom (on the board through every swimlane);
/// `cells` the innermost groups, for "select all in the group".
struct TaskNav: Equatable {
    var columns: [[UUID]]
    var cells: [[UUID]]

    enum Step { case up, down, left, right }

    init(columns: [[UUID]], cells: [[UUID]]) { self.columns = columns; self.cells = cells }

    init(_ groups: [TaskGroup], lanes: [TaskGroup], layout: TaskLayout) {
        if layout == .board {
            columns = groups.map { g in lanes.isEmpty ? g.tasks.map(\.id) : lanes.flatMap { taskCell(g, $0).map(\.id) } }
            cells = lanes.isEmpty ? columns : lanes.flatMap { lane in groups.map { taskCell($0, lane).map(\.id) } }
        } else {
            cells = groups.flatMap { g in g.subgroups.isEmpty ? [g.tasks.map(\.id)] : g.subgroups.map { $0.tasks.map(\.id) } }
            var seen = Set<UUID>()  // a task with two labels is in two groups; the keys stop at the first
            columns = [cells.joined().filter { seen.insert($0).inserted }]
        }
    }

    var all: [UUID] { Array(columns.joined()) }

    /// The card one step from `from`: up and down in its column, left and right to the nearest column with cards, at
    /// the same height or its last card. From no card, or one no longer shown: the first card.
    func step(from: UUID?, _ step: Step) -> UUID? {
        guard let from, let c = columns.firstIndex(where: { $0.contains(from) }), let r = columns[c].firstIndex(of: from) else {
            return columns.first { !$0.isEmpty }?.first
        }
        switch step {
        case .up: return columns[c][max(0, r - 1)]
        case .down: return columns[c][min(columns[c].count - 1, r + 1)]
        case .left, .right:
            let d = step == .right ? 1 : -1
            var j = c + d
            while columns.indices.contains(j), columns[j].isEmpty { j += d }
            return columns.indices.contains(j) ? columns[j][min(r, columns[j].count - 1)] : from
        }
    }

    /// The innermost group that holds the card, or every card when there is none.
    func cell(of id: UUID?) -> [UUID] { id.flatMap { id in cells.first { $0.contains(id) } } ?? all }
}

extension Array where Element == TaskItem {
    /// Puts tasks before `before` in the store's order and changes nothing else: a drop in manual order inside a group
    /// that is not a status (those go through `move`).
    mutating func place(_ ids: Set<UUID>, before: UUID) {
        guard !ids.contains(before) else { return }
        let moved = filter { ids.contains($0.id) }
        removeAll { ids.contains($0.id) }
        insert(contentsOf: moved, at: firstIndex { $0.id == before } ?? count)
    }
}

enum TaskDue {
    /// The due dates the ⇧D menu offers, as the start of each day.
    static func presets(now: Date = Date(), calendar: Calendar = .current) -> [(title: String, date: Date)] {
        let today = calendar.startOfDay(for: now)
        func add(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: today) ?? today }
        let toFriday = (6 - calendar.component(.weekday, from: today) + 7) % 7  // weekday 6 is Friday
        return [("Today", today), ("Tomorrow", add(1)), ("End of this week", add(toFriday)), ("In one week", add(7)),
                ("In two weeks", add(14)), ("In one month", calendar.date(byAdding: .month, value: 1, to: today) ?? today)]
    }

    /// A date typed in words or numbers ("next friday", "dec 24", "2027-01-05"), as the start of its day.
    static func parse(_ text: String, calendar: Calendar = .current) -> Date? {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let date = detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.date else { return nil }
        return calendar.startOfDay(for: date)
    }
}
