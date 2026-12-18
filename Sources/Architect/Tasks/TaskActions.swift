import SwiftUI

/// What a card, a row or a group header asks the board to do.
enum TaskAction {
    case click(UUID)
    case open(UUID)
    case send(UUID)
    /// The terminal Claude works on it in, or its Claude session resumed when that terminal is gone.
    case session(UUID)
    /// A new task in a group (and swimlane), which gives it their values.
    case new(TaskGroup?, TaskGroup?)
    case drop(Set<UUID>, TaskGroup, TaskGroup?, before: UUID?)
    /// These act on the card's targets: the selection when it is in it, else just the card.
    case move(UUID, TaskStatus)
    case menu(UUID, TaskMenuKind)
    case delete(UUID)
    case accept(UUID, TaskStatus)
    case decline(UUID)
}

extension Project {
    /// What the board shows now, with defaults for a project that never changed it.
    var board: TaskBoardState {
        get { taskBoard ?? TaskBoardState() }
        set { taskBoard = newValue }
    }
}

extension TasksView {
    var options: TaskViewOptions { project.board.options }

    /// The groups shown, the swimlanes (board only) and where the arrow keys go, worked out once per use.
    var arrangement: (groups: [TaskGroup], lanes: [TaskGroup], nav: TaskNav) {
        let o = options
        let groups = project.arranged(project.board.filters, search: TaskFilter(query: query), options: o)
        let lanes = o.layout == .board ? project.lanes(groups, by: o.subgroup) : []
        return (groups, lanes, TaskNav(groups, lanes: lanes, layout: o.layout))
    }

    private var onBoard: Bool { draft == nil && opened.flatMap(project.tasks.task) == nil }
    private var openedTask: UUID? { draft == nil ? opened.flatMap(project.tasks.task)?.id : nil }

    /// What a key or menu acts on: the open task, else the selection, else the task the arrow keys are on.
    var targets: Set<UUID> {
        if let openedTask { return [openedTask] }
        let picked = selection.filter { project.tasks.task($0) != nil }
        return picked.isEmpty ? Set([cursor].compactMap { $0 }.filter { project.tasks.task($0) != nil }) : picked
    }

    /// The tasks a card's menu acts on: the whole selection when this card is in it, else just this card.
    func targets(_ id: UUID) -> Set<UUID> { selection.contains(id) ? selection : [id] }

    // MARK: commands

    func commandTitle(_ id: String) -> String? {
        switch id {
        case "tasks.toggleLayout": options.layout == .board ? "Show Tasks as List" : "Show Tasks as Board"
        case "tasks.toggleCanceled": options.showCanceled ? "Hide Canceled Tasks" : "Show Canceled Tasks"
        default: nil
        }
    }

    func enabled(_ id: String) -> Bool {
        let board = onBoard, onTask = board && cursor.flatMap(project.tasks.task) != nil
        switch id {
        case "tasks.new": return draft == nil
        case "tasks.open", "tasks.peek", "tasks.select": return onTask
        case "tasks.back": return board && (peek != nil || !selection.isEmpty)
        case "tasks.down", "tasks.up": return board || openedTask != nil
        case "tasks.left", "tasks.right", "tasks.extendLeft", "tasks.extendRight": return board && options.layout == .board
        case "tasks.extendDown", "tasks.extendUp", "tasks.selectAll": return board
        case "tasks.search", "tasks.addFilter", "tasks.toggleLayout", "tasks.toggleCanceled", "tasks.saveView": return board
        case "tasks.moveRight", "tasks.moveLeft": return board && options.group == .status && !targets.isEmpty
        default: return draft == nil && !targets.isEmpty  // the property menus, delete, copy, actions
        }
    }

    func perform(_ id: String) {
        let picked = targets
        func step(_ s: TaskNav.Step, extend: Bool = false) {
            let nav = arrangement.nav
            if let opened = openedTask {  // J and K go through the tasks shown without leaving the one open
                let all = nav.all
                if let i = all.firstIndex(of: opened), all.indices.contains(i + (s == .down ? 1 : -1)) { open(all[i + (s == .down ? 1 : -1)]) }
                return
            }
            guard let next = nav.step(from: cursor, s) else { return }
            if extend { selection.formUnion([cursor, next].compactMap { $0 }) }
            cursor = next
            if peek != nil { peek = next }
        }
        switch id {
        case "tasks.new": newDraft(in: [])
        case "tasks.open": if let cursor { open(cursor) }
        case "tasks.peek": peek = peek == cursor ? nil : cursor
        case "tasks.back": if peek != nil { peek = nil } else { selection = [] }
        case "tasks.down": step(.down)
        case "tasks.up": step(.up)
        case "tasks.left": step(.left)
        case "tasks.right": step(.right)
        case "tasks.extendDown": step(.down, extend: true)
        case "tasks.extendUp": step(.up, extend: true)
        case "tasks.extendLeft": step(.left, extend: true)
        case "tasks.extendRight": step(.right, extend: true)
        case "tasks.select": if let cursor { if selection.contains(cursor) { selection.remove(cursor) } else { selection.insert(cursor) } }
        case "tasks.selectAll": selection.formUnion(arrangement.nav.cell(of: cursor))
        case "tasks.status": menu = TaskMenuState(kind: .status, ids: picked)
        case "tasks.priority": menu = TaskMenuState(kind: .priority, ids: picked)
        case "tasks.labels": menu = TaskMenuState(kind: .labels, ids: picked)
        case "tasks.assignee": menu = TaskMenuState(kind: .assignee, ids: picked)
        case "tasks.estimate": menu = TaskMenuState(kind: .estimate, ids: picked)
        case "tasks.dueDate": menu = TaskMenuState(kind: .dueDate, ids: picked)
        case "tasks.actions": menu = TaskMenuState(kind: .actions, ids: picked)
        case "tasks.addFilter": menu = TaskMenuState(kind: .filter, ids: [])
        case "tasks.delete": deleting = project.tasks.filter { picked.contains($0.id) }
        case "tasks.copyId": copy(ordered(picked).map(project.ref).joined(separator: ", "))
        case "tasks.copyBranch": copy(ordered(picked).map(project.branchName).joined(separator: "\n"))
        case "tasks.search": searchFocus = true
        case "tasks.moveRight": shiftSelected(1)
        case "tasks.moveLeft": shiftSelected(-1)
        case "tasks.toggleLayout": project.board.options.layout = options.layout == .board ? .list : .board
        case "tasks.toggleCanceled": project.board.options.showCanceled.toggle()
        case "tasks.saveView": savingView = true
        default: break
        }
    }

    // MARK: cards and rows

    func act(_ a: TaskAction) {
        switch a {
        case .click(let id): click(id)
        case .open(let id): open(id)
        case .send(let id): sendToDev(id)
        case .session(let id): goToSession(id)
        case .new(let group, let lane): newDraft(in: [group, lane].compactMap { $0 })
        case .drop(let ids, let column, let lane, let before): drop(ids, into: column, lane: lane, before: before)
        case .move(let id, let status): moveTasks(targets(id), to: status)
        case .menu(let id, let kind): menu = TaskMenuState(kind: kind, ids: targets(id))
        case .delete(let id): deleting = project.tasks.filter { targets(id).contains($0.id) }
        case .accept(let id, let status): project.tasks.accept(id, into: status)
        case .decline(let id): project.tasks.decline(id)
        }
    }

    private func click(_ id: UUID) {
        boardFocus = true
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            cursor = id
        } else if flags.contains(.shift), let from = cursor {
            let flat = arrangement.nav.all
            if let a = flat.firstIndex(of: from), let b = flat.firstIndex(of: id) { selection.formUnion(flat[min(a, b)...max(a, b)]) }
            cursor = id
        } else {
            open(id)
        }
    }

    /// A drop into a group (and swimlane) gives the tasks its values. A status goes through `moveTasks`, at the spot
    /// in manual order; in another order only the status changes. ponytail: into a label group the label is added and
    /// the one it came from kept, as the drag does not say which group it left.
    private func drop(_ ids: Set<UUID>, into column: TaskGroup, lane: TaskGroup?, before: UUID?) {
        let groups = [column, lane].compactMap { $0 }, manual = options.order == .manual
        let others = groups.filter { $0.field != .status }
        if !others.isEmpty { edit(ids) { t in others.forEach { $0.field.apply($0.value, to: &t) } } }
        if let status = groups.first(where: { $0.field == .status }).flatMap({ TaskStatus(rawValue: $0.value) }) {
            let moving = manual ? ids : ids.filter { project.tasks.task($0)?.status != status }
            if !moving.isEmpty { moveTasks(moving, to: status, before: manual ? before : nil) }
        } else if manual, let before {
            project.tasks.place(ids, before: before)
        }
    }

    /// One change to many tasks, written to the store once.
    func edit(_ ids: Set<UUID>, _ change: (inout TaskItem) -> Void) {
        var tasks = project.tasks
        for id in ids { tasks.set(id, change) }
        if tasks != project.tasks { project.tasks = tasks }
    }

    /// ⌥⌘→ and ⌥⌘←: every targeted card goes one column on, each column's cards together and in their order.
    private func shiftSelected(_ delta: Int) {
        let all = arrangement.groups.compactMap { TaskStatus(rawValue: $0.value) }, picked = targets
        for (i, status) in all.enumerated() {
            let ids = Set(project.tasks.filter { $0.status == status && picked.contains($0.id) }.map(\.id))
            let to = i + delta
            if !ids.isEmpty, all.indices.contains(to) { moveTasks(ids, to: all[to]) }
        }
    }

    private func ordered(_ ids: Set<UUID>) -> [TaskItem] { project.tasks.filter { ids.contains($0.id) } }

    private func copy(_ text: String) { Toast.shared.copy(text) }

    // MARK: drafts

    /// A new task with the values of the groups it was asked for in, or else of the filters that keep one value each,
    /// as Linear fills in a new issue from the view it is made in.
    func newDraft(in groups: [TaskGroup] = [], parent: TaskItem? = nil) {
        var t = TaskItem(title: "", status: parent.map { $0.status.isClosed || $0.status == .inbox ? .backlog : $0.status } ?? .backlog)
        t.parent = parent?.id
        if parent == nil {
            let filters = project.board.filters
            for f in TaskField.groupings where filters[f].count == 1 { f.apply(filters[f][0], to: &t) }
            for g in groups { g.field.apply(g.value, to: &t) }
        }
        draft = t
        peek = nil
        menu = nil
    }

    func create(send: Bool) {
        guard var t = draft, !t.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        t.createdAt = Date(); t.updatedAt = t.createdAt
        project.tasks.append(t)
        draft = nil
        open(t.id)
        if send { sendToDev(t.id) }
    }

    func open(_ id: UUID) {
        opened = id; cursor = id; peek = nil
    }

    func delete(_ ids: Set<UUID>) {
        project.tasks.delete(ids)
        selection.subtract(ids)
        if let o = opened, ids.contains(o) { opened = nil }
    }
}
