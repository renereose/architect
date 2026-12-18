import Foundation

/// A property of a task that the board filters, groups or orders by. Every task has one or more values for it as text
/// (see `values(of:in:)`), so each field filters and groups the same way.
enum TaskField: String, Codable, CaseIterable, Identifiable {
    case status, priority, assignee, label, cycle, milestone, blocked, agent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .status: "Status"
        case .priority: "Priority"
        case .assignee: "Assignee"
        case .label: "Label"
        case .cycle: "Cycle"
        case .milestone: "Milestone"
        case .blocked: "Has a blocker"
        case .agent: "Filed by an agent"
        }
    }

    /// What the board can group by; the other two are yes or no.
    static let groupings: [TaskField] = [.status, .priority, .assignee, .label, .cycle, .milestone]
    /// The value of a task without one: no assignee, label, cycle or milestone. "" is taken: it is plain Claude as assignee.
    static let none = "(none)"
}

enum TaskLayout: String, Codable, CaseIterable { case board, list }

/// The order inside a group. Manual is the store's order, the one dragging sets.
enum TaskOrder: String, Codable, CaseIterable {
    case manual, priority, created, updated, due

    var title: String {
        switch self {
        case .manual: "Manual"
        case .priority: "Priority"
        case .created: "Created"
        case .updated: "Updated"
        case .due: "Due date"
        }
    }
}

/// Which done and canceled tasks show, by when they were closed.
enum TaskCompleted: String, Codable, CaseIterable {
    case none, day, week, all

    var title: String {
        switch self {
        case .none: "None"
        case .day: "Past day"
        case .week: "Past week"
        case .all: "All"
        }
    }
}

/// What a card or a row shows besides its title.
enum TaskProperty: String, Codable, CaseIterable {
    case id, priority, description, labels, assignee, estimate, dueDate, subtasks

    var title: String {
        switch self {
        case .id: "ID"
        case .priority: "Priority"
        case .description: "Description"
        case .labels: "Labels"
        case .assignee: "Assignee"
        case .estimate: "Estimate"
        case .dueDate: "Due date"
        case .subtasks: "Sub-tasks"
        }
    }
}

/// The filter chips: each field keeps the tasks with any of its values, and the fields combine with "and". A field
/// with no values is no filter. Values are kept as `TaskField.values(of:in:)` gives them.
struct TaskFilters: Codable, Hashable {
    var values: [String: [String]] = [:]

    subscript(field: TaskField) -> [String] {
        get { values[field.rawValue] ?? [] }
        set { values[field.rawValue] = newValue.isEmpty ? nil : newValue }
    }

    mutating func toggle(_ value: String, in field: TaskField) {
        if self[field].contains(value) { self[field].removeAll { $0 == value } } else { self[field].append(value) }
    }

    var isEmpty: Bool { values.values.allSatisfy(\.isEmpty) }
}

/// How the board shows its tasks: layout, grouping, order and what a card shows.
struct TaskViewOptions: Codable, Hashable {
    var layout = TaskLayout.board
    var group = TaskField.status
    /// The second level: a swimlane on the board, a sub-heading in the list.
    var subgroup: TaskField?
    var order = TaskOrder.manual
    /// In the order of `TaskProperty.allCases`, so the file does not change from one save to the next.
    var shown = TaskProperty.allCases
    var showEmptyGroups = true
    var completed = TaskCompleted.all
    var showCanceled = false

    init() {}

    mutating func toggle(_ p: TaskProperty) {
        let on = shown.contains(p)
        shown = TaskProperty.allCases.filter { $0 == p ? !on : shown.contains($0) }
    }

    /// Each field falls back to its default on its own, so a file with an unknown value still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        layout = (try? c.decode(TaskLayout.self, forKey: .layout)) ?? layout
        group = (try? c.decode(TaskField.self, forKey: .group)) ?? group
        subgroup = try? c.decodeIfPresent(TaskField.self, forKey: .subgroup)
        order = (try? c.decode(TaskOrder.self, forKey: .order)) ?? order
        shown = ((try? c.decode([String].self, forKey: .shown)) ?? shown.map(\.rawValue)).compactMap { TaskProperty(rawValue: $0) }
        showEmptyGroups = (try? c.decode(Bool.self, forKey: .showEmptyGroups)) ?? showEmptyGroups
        completed = (try? c.decode(TaskCompleted.self, forKey: .completed)) ?? completed
        showCanceled = (try? c.decode(Bool.self, forKey: .showCanceled)) ?? showCanceled
    }
}

/// A named filter with its display options, shown as a tab above the board.
struct SavedTaskView: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var filters = TaskFilters()
    var options = TaskViewOptions()

    /// Linear's standard views. They set only the filters, so the layout picked stays; fixed ids, so the tab picked
    /// is remembered.
    static let builtIn: [SavedTaskView] = [
        SavedTaskView(id: fixed(1), name: "All"),
        SavedTaskView(id: fixed(2), name: "Active", filters: TaskFilters(values: ["status": ["ready", "dev", "review"]])),
        SavedTaskView(id: fixed(3), name: "Backlog", filters: TaskFilters(values: ["status": ["backlog"]])),
        SavedTaskView(id: fixed(4), name: "My tasks", filters: TaskFilters(values: ["assignee": [TaskItem.me]])),
        SavedTaskView(id: fixed(5), name: "Agent tasks", filters: TaskFilters(values: ["agent": ["yes"]])),
        SavedTaskView(id: fixed(6), name: "Needs triage", filters: TaskFilters(values: ["status": ["inbox"]])),
    ]

    private static func fixed(_ n: Int) -> UUID { UUID(uuidString: "7A5C0000-0000-4000-8000-00000000000\(n)")! }

    var isBuiltIn: Bool { Self.builtIn.contains { $0.id == id } }
}

/// What the board of a project shows now, kept with the project: the view picked, and the filters and options,
/// which may differ from that view's until saved.
struct TaskBoardState: Codable, Hashable {
    var view: UUID?
    var filters = TaskFilters()
    var options = TaskViewOptions()
}
