import SwiftUI

/// The board, or one task in full in its place. As in Linear: a click opens a task, ⌘-click or X selects, Space
/// peeks; Escape or the back button returns to the board with the selection kept.
struct TasksView: View {
    @EnvironmentObject private var terminals: Terminals
    @Binding var project: Project
    @AppStorage("tab") private var tab: ProjectTab = .tasks
    @AppStorage("tasks.showCanceled") private var showCanceled = false
    /// The task shown in full, and a new one being written.
    @State private var opened: UUID?
    @State private var draft: TaskItem?
    @State private var peek: UUID?
    @State private var deleting: [TaskItem] = []
    @State private var spot: DropSpot?
    @State private var filter = TaskFilter()
    /// The selected cards, and the one the arrow keys are on.
    @State private var selection: Set<UUID> = []
    @State private var cursor: UUID?
    @State private var heights: [UUID: CGFloat] = [:]
    /// A move to done that would leave sub-tasks open, waiting for an answer.
    @State private var closing: Closing?
    /// A blocked task waiting for "send anyway".
    @State private var sending: UUID?
    @State private var settings = false
    @FocusState private var boardFocus: Bool
    @FocusState private var searchFocus: Bool

    struct Closing { var ids: Set<UUID>; var status: TaskStatus; var before: UUID?; var parents: [UUID] }

    var body: some View {
        Group {
            if draft != nil {
                // A view that goes away writes its last edits: once the draft is gone they have nowhere to go.
                detail(Binding(get: { draft ?? TaskItem(title: "") }, set: { if draft != nil { draft = $0 } }), isDraft: true)
            } else if let opened, project.tasks.task(opened) != nil {
                detail(Binding(get: { project.tasks.task(opened) ?? TaskItem(title: "") }, set: { new in project.tasks.set(opened) { $0 = new } }), isDraft: false)
                    .id(opened)
            } else {
                board
            }
        }
        .confirmationDialog(deleting.count == 1 ? "Delete \(project.ref(deleting[0])) \u{201C}\(deleting[0].title)\u{201D}?" : "Delete \(deleting.count) tasks?",
                            isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } })) {
            Button("Delete", role: .destructive) { delete(Set(deleting.map(\.id))) }
        } message: { Text("This can't be undone.") }
        .confirmationDialog(closingTitle, isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } })) {
            if let c = closing {
                Button("Close Sub-tasks Too") {
                    let subs = c.parents.flatMap { project.tasks.openSubtasks(of: $0) }.map(\.id)
                    project.tasks.move(c.ids.union(subs), to: c.status, before: c.before)
                }
                Button(c.ids.count == 1 ? "Only This Task" : "Only These Tasks") { project.tasks.move(c.ids, to: c.status, before: c.before) }
            }
        } message: { Text("Its sub-tasks that are not done or canceled stay open unless you close them too.") }
        .confirmationDialog(sendingTitle, isPresented: Binding(get: { sending != nil }, set: { if !$0 { sending = nil } })) {
            Button("Send Anyway") { if let id = sending { start(id) } }
        } message: { Text("Claude starts on it although the tasks blocking it are not done.") }
        .onAppear(perform: registerCommands)
        .onDisappear { ["tasks.new", "tasks.toggleCanceled"].forEach(CommandRegistry.shared.unregister) }
    }

    private var closingTitle: String {
        guard let c = closing else { return "" }
        let open = c.parents.flatMap { project.tasks.openSubtasks(of: $0) }.count
        return (c.parents.count == 1 ? project.ref(c.parents[0]) + " has" : "\(c.parents.count) tasks have") + " \(open) open sub-task\(open == 1 ? "" : "s")"
    }

    private var sendingTitle: String {
        guard let id = sending else { return "" }
        return "\(project.ref(id)) is blocked by " + project.tasks.openBlockers(of: id).map(project.ref).joined(separator: ", ")
    }

    private func registerCommands() {
        CommandRegistry.shared.register(Command(id: "tasks.new", title: { "New Task" }, group: "Tasks", run: { newDraft() }))
        CommandRegistry.shared.register(Command(id: "tasks.toggleCanceled", title: { showCanceled ? "Hide Canceled Tasks" : "Show Canceled Tasks" },
                                                group: "Tasks", run: { showCanceled.toggle() }))
    }

    // MARK: detail

    private func detail(_ task: Binding<TaskItem>, isDraft: Bool) -> some View {
        TaskDetail(project: $project, task: task, isDraft: isDraft,
                   onBack: { draft = nil; opened = nil; boardFocus = true },
                   onCreate: create,
                   onStatus: { s in
                       if isDraft { draft?.status = s } else { moveTasks([task.wrappedValue.id], to: s) }
                   },
                   onOpen: { id in draft = nil; open(id) },
                   onAddSubtask: { newDraft(parent: task.wrappedValue) },
                   onSend: { sendToDev(task.wrappedValue.id) },
                   onSession: { s in terminals.show(s.id, in: project.id); tab = .sessions },
                   sessionName: { id in terminals.sessions.first { $0.id == id }.map(terminals.name) },
                   onDelete: { delete([task.wrappedValue.id]) })
    }

    private func newDraft(_ status: TaskStatus = .backlog, parent: TaskItem? = nil) {
        var t = TaskItem(title: "", status: parent.map { $0.status.isClosed || $0.status == .inbox ? .backlog : $0.status } ?? status)
        t.parent = parent?.id
        draft = t
        peek = nil
    }

    private func create(send: Bool) {
        guard var t = draft, !t.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        t.createdAt = Date(); t.updatedAt = t.createdAt
        project.tasks.append(t)
        draft = nil
        open(t.id)
        if send { sendToDev(t.id) }
    }

    private func open(_ id: UUID) {
        opened = id; cursor = id; peek = nil
    }

    private func delete(_ ids: Set<UUID>) {
        project.tasks.delete(ids)
        selection.subtract(ids)
        if let o = opened, ids.contains(o) { opened = nil }
    }

    // MARK: board

    private var columns: [TaskStatus] { TaskStatus.allCases.filter { $0 != .canceled || showCanceled } }

    private var board: some View {
        VStack(alignment: .leading, spacing: 12) {
            CycleStrip(project: $project)
            HStack(spacing: 8) {
                Button("New task") { newDraft() }.buttonStyle(ArchButton(primary: true))
                Spacer()
                Text("Send to dev with").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                SendWithMenu(selection: Binding(get: { project.sendWith ?? "" }, set: { project.sendWith = ($0 ?? "").isEmpty ? nil : $0 }),
                             root: project.activePath)
                IconButton("gearshape", "Task ids…") { settings = true }
                    .popover(isPresented: $settings) { TaskKeyPopover(project: $project) }
            }
            filterBar
            // Columns share the width; below 190 points each they scroll sideways.
            GeometryReader { g in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(columns) { status in
                            column(for: status).frame(width: max(190, (g.size.width - CGFloat(columns.count - 1) * 10) / CGFloat(columns.count)))
                        }
                    }
                }
            }
            .focusable().focusEffectDisabled().focused($boardFocus)
            .onKeyPress(phases: .down) { press in key(press) }
        }
        .padding(16)
        .onAppear { boardFocus = true }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                TextField("Search tasks or ids", text: $filter.query).textFieldStyle(.plain).font(.system(size: 12)).focused($searchFocus)
                    .onSubmit { boardFocus = true }.accessibilityLabel("Search tasks")
            }
            .padding(.horizontal, 8).frame(width: 220, height: 26)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(searchFocus ? Theme.accent : Theme.line, lineWidth: 1))
            Menu {
                Button("Any label") { filter.label = nil }
                Divider()
                ForEach(project.tasks.allLabels, id: \.self) { label in
                    Button { filter.label = label } label: { Text(filter.label == label ? "\u{2713} \(label)" : label) }
                }
            } label: { Text(filter.label ?? "Label") }
                .menuStyle(.borderlessButton).fixedSize().disabled(project.tasks.allLabels.isEmpty)
            Menu {
                Button("Any priority") { filter.priority = nil }
                Divider()
                ForEach(TaskPriority.allCases) { p in
                    Button { filter.priority = p } label: { Text(filter.priority == p ? "\u{2713} \(p.title)" : p.title) }
                }
            } label: { Text(filter.priority?.title ?? "Priority") }
                .menuStyle(.borderlessButton).fixedSize()
            if filter.isActive {
                Button("Clear") { filter = TaskFilter() }.buttonStyle(ArchButton()).help("Clear the search and filters")
            }
            Toggle("Show canceled", isOn: $showCanceled).toggleStyle(.checkbox).font(.system(size: 12))
            Spacer()
            if !selection.isEmpty {
                Text("\(selection.count) selected").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            // ⌘F focuses the search field.
            Button("") { searchFocus = true }.keyboardShortcut("f", modifiers: .command).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    private func visible(_ status: TaskStatus) -> [TaskItem] {
        project.tasks.filter { $0.status == status && filter.matches($0, id: project.ref($0)) }
    }

    /// What a key or menu acts on: the selection, else the card the arrow keys are on.
    private var targets: Set<UUID> { selection.isEmpty ? Set([cursor].compactMap { $0 }) : selection }

    /// The cards a menu acts on: the whole selection when this card is in it, else just this card.
    private func targets(_ task: TaskItem) -> Set<UUID> { selection.contains(task.id) ? selection : [task.id] }

    /// Moves tasks, asking first when that would close a parent with open sub-tasks.
    private func moveTasks(_ ids: Set<UUID>, to status: TaskStatus, before: UUID? = nil) {
        if status == .done {
            let parents = project.tasks.closingWithOpenSubtasks(ids)
            if !parents.isEmpty { closing = Closing(ids: ids, status: status, before: before, parents: parents); return }
        }
        project.tasks.move(ids, to: status, before: before)
    }

    private func click(_ task: TaskItem) {
        boardFocus = true
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selection.contains(task.id) { selection.remove(task.id) } else { selection.insert(task.id) }
            cursor = task.id
        } else if flags.contains(.shift), let from = cursor {
            let flat = columns.flatMap { visible($0) }.map(\.id)
            if let a = flat.firstIndex(of: from), let b = flat.firstIndex(of: task.id) { selection.formUnion(flat[min(a, b)...max(a, b)]) }
            cursor = task.id
        } else {
            open(task.id)
        }
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        let mods = press.modifiers
        let cols = columns.map { visible($0).map(\.id) }
        switch press.key {
        case .upArrow, .downArrow, .leftArrow, .rightArrow:
            if mods.contains(.option) && mods.contains(.command) && (press.key == .leftArrow || press.key == .rightArrow) {
                shiftSelected(press.key == .rightArrow ? 1 : -1)
                return .handled
            }
            guard let from = cursor, let c = cols.firstIndex(where: { $0.contains(from) }), let r = cols[c].firstIndex(of: from) else {
                cursor = cols.first(where: { !$0.isEmpty })?.first
                return .handled
            }
            var next: UUID?
            switch press.key {
            case .upArrow: next = cols[c][max(0, r - 1)]
            case .downArrow: next = cols[c][min(cols[c].count - 1, r + 1)]
            default:
                let step = press.key == .rightArrow ? 1 : -1
                var j = c + step
                while cols.indices.contains(j), cols[j].isEmpty { j += step }
                if cols.indices.contains(j) { next = cols[j][min(r, cols[j].count - 1)] }
            }
            if let next { cursor = next; if peek != nil { peek = next } }
            return .handled
        case .return:
            guard let cursor, project.tasks.task(cursor) != nil else { return .ignored }
            open(cursor)
            return .handled
        case .space:
            guard let cursor else { return .ignored }
            peek = peek == cursor ? nil : cursor
            return .handled
        case .delete where mods.contains(.command):
            deleting = project.tasks.filter { targets.contains($0.id) }
            return .handled
        case .escape:
            if peek != nil { peek = nil } else { selection = [] }
            return .handled
        default:
            guard press.characters == "x", mods.isEmpty || mods == .shift, let cursor else { return .ignored }
            if selection.contains(cursor) { selection.remove(cursor) } else { selection.insert(cursor) }
            return .handled
        }
    }

    /// ⌥⌘→ and ⌥⌘←: every targeted card goes one column on, each column's cards together and in their order.
    private func shiftSelected(_ delta: Int) {
        let all = columns, picked = targets
        for (i, status) in all.enumerated() {
            let ids = Set(project.tasks.filter { $0.status == status && picked.contains($0.id) }.map(\.id))
            let to = i + delta
            if !ids.isEmpty, all.indices.contains(to) { moveTasks(ids, to: all[to]) }
        }
    }

    /// Starts Claude on a task, after a confirmation when open tasks block it.
    private func sendToDev(_ id: UUID) {
        switch project.tasks.sendCheck(id) {
        case .notOpen: return
        case .blocked: sending = id
        case .ok: start(id)
        }
    }

    /// Starts a `claude` session in a new terminal with the task as its prompt, then moves it to In dev, assigned to
    /// what started it and linked to that terminal.
    private func start(_ id: UUID) {
        guard let t = project.tasks.task(id) else { return }
        let with = t.sendWith ?? project.sendWith ?? ""
        guard let session = terminals.startClaude(in: project, prompt: "Task \(project.ref(t)): " + t.prompt, with: with) else { return }
        project.tasks.set(id) {
            $0.status = .dev
            $0.session = TaskSession(id: session, name: SendWith.label(with))
            if $0.assignee == nil { $0.assignee = with }
        }
    }

    private func tint(_ status: TaskStatus) -> Color {
        switch status {
        case .inbox: Theme.blue
        case .backlog: Theme.secondary.opacity(0.6)
        case .ready: Theme.secondary
        case .dev: Theme.accent
        case .review: Theme.purple
        case .done: Theme.green
        case .canceled: Theme.secondary.opacity(0.4)
        }
    }

    private func column(for status: TaskStatus) -> some View {
        let tasks = visible(status)
        let line = Capsule().fill(Theme.accent).frame(height: 2)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(tint(status)).frame(width: 7, height: 7)
                Text(status.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.primary)
                Text("\(tasks.count)").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                Spacer()
                Button { newDraft(status) } label: {
                    Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.secondary).frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("New task in \(status.title)").accessibilityLabel("New task in \(status.title)")
            }
            .padding(.horizontal, 4).padding(.bottom, 2)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(Array(tasks.enumerated()), id: \.element.id) { i, task in
                        if spot == DropSpot(status: status, before: task.id) { line }
                        card(for: task)
                            .onDrop(of: [.plainText], delegate: TaskDrop(status: status, card: task.id, next: i + 1 < tasks.count ? tasks[i + 1].id : nil,
                                                                         height: heights[task.id] ?? 60, spot: $spot) { moveTasks($0, to: status, before: $1) })
                    }
                    if spot == DropSpot(status: status, before: nil) { line }
                }
            }
        }
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.window, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent.opacity(0.5), lineWidth: spot?.status == status ? 1 : 0))
        // Over a column's header or gaps a card goes to the end of it.
        .onDrop(of: [.plainText], delegate: TaskDrop(status: status, spot: $spot) { moveTasks($0, to: status, before: $1) })
    }

    // ponytail: blocked and progress scan every task for every card, quadratic; fine for hundreds of tasks.
    private func card(for task: TaskItem) -> some View {
        TaskCard(task: task, ref: project.ref(task), blocked: project.tasks.isBlocked(task.id), progress: project.tasks.progress(of: task.id),
                 selected: selection.contains(task.id), focused: cursor == task.id, onSend: { sendToDev(task.id) })
            .background(GeometryReader { g in Color.clear.onAppear { heights[task.id] = g.size.height }.onChange(of: g.size.height) { heights[task.id] = $0 } })
            .onTapGesture { click(task) }
            .popover(isPresented: Binding(get: { peek == task.id }, set: { if !$0 && peek == task.id { peek = nil } }), arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 0) {
                    TaskPeek(project: project, task: task)
                    Button("Open") { open(task.id) }.buttonStyle(ArchButton()).padding([.horizontal, .bottom], 14)
                }
            }
            // A card in the selection drags all of it; ids as text, so text from elsewhere matches no task.
            .onDrag {
                let ids = project.tasks.map(\.id).filter { targets(task).contains($0) }
                return NSItemProvider(object: ids.map(\.uuidString).joined(separator: ",") as NSString)
            }
            .contextMenu {
                Button("Open") { open(task.id) }
                if task.status == .inbox {
                    Button("Accept into Backlog") { project.tasks.accept(task.id, into: .backlog) }
                    Button("Accept into Ready") { project.tasks.accept(task.id, into: .ready) }
                    Button("Decline") { project.tasks.decline(task.id) }
                }
                if project.tasks.sendCheck(task.id) != .notOpen { Button("Send to dev") { sendToDev(task.id) } }
                Divider()
                ForEach(TaskStatus.allCases) { status in
                    Button("Move to \(status.title)") { moveTasks(targets(task), to: status) }
                }
                Divider()
                Button("Delete…", role: .destructive) { deleting = project.tasks.filter { targets(task).contains($0.id) } }
            }
    }
}
