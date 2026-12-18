import SwiftUI

struct TasksView: View {
    @EnvironmentObject private var terminals: Terminals
    @Binding var project: Project
    @State private var editing: TaskItem?
    @State private var deleting: [TaskItem] = []
    @State private var spot: DropSpot?
    @State private var filter = TaskFilter()
    /// The selected cards, and the one the arrow keys move from.
    @State private var selection: Set<UUID> = []
    @State private var cursor: UUID?
    @State private var heights: [UUID: CGFloat] = [:]
    @FocusState private var boardFocus: Bool
    @FocusState private var searchFocus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button("New task") { editing = TaskItem(title: "") }.buttonStyle(ArchButton(primary: true))
                Spacer()
                Text("Send to dev with").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                SendWithMenu(selection: Binding(get: { project.sendWith ?? "" }, set: { project.sendWith = ($0 ?? "").isEmpty ? nil : $0 }),
                             root: project.activePath)
            }
            filterBar
            // Columns share the width; below 200 points each they scroll sideways.
            GeometryReader { g in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(TaskStatus.allCases) { status in
                            column(for: status).frame(width: max(200, (g.size.width - 40) / 5))
                        }
                    }
                }
            }
            .focusable().focusEffectDisabled().focused($boardFocus)
            .onKeyPress(phases: .down) { press in key(press) }
        }
        .padding(16)
        .sheet(item: $editing) { task in
            TaskSheet(task: task, isNew: !project.tasks.contains { $0.id == task.id }, project: project,
                      onSave: { save($0, from: task, send: $1) }, onDelete: { project.tasks.removeAll { $0.id == task.id } })
        }
        .confirmationDialog(deleting.count == 1 ? "Delete \u{201C}\(deleting[0].title)\u{201D}?" : "Delete \(deleting.count) tasks?",
                            isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } })) {
            Button("Delete", role: .destructive) {
                let ids = Set(deleting.map(\.id))
                project.tasks.removeAll { ids.contains($0.id) }
                selection.subtract(ids)
            }
        } message: { Text("This can't be undone.") }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                TextField("Search tasks", text: $filter.query).textFieldStyle(.plain).font(.system(size: 12)).focused($searchFocus)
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
            Spacer()
            // ⌘F focuses the search field.
            Button("") { searchFocus = true }.keyboardShortcut("f", modifiers: .command).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    private func visible(_ status: TaskStatus) -> [TaskItem] { project.tasks.filter { $0.status == status && filter.matches($0) } }

    /// The cards a menu or key acts on: the whole selection when this card is in it, else just this card.
    private func targets(_ task: TaskItem) -> Set<UUID> { selection.contains(task.id) ? selection : [task.id] }

    private func moveTasks(_ ids: Set<UUID>, to status: TaskStatus, before: UUID? = nil) {
        project.tasks.move(ids, to: status, before: before)
    }

    private func click(_ task: TaskItem) {
        boardFocus = true
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selection.contains(task.id) { selection.remove(task.id) } else { selection.insert(task.id) }
        } else if flags.contains(.shift), let from = cursor {
            let flat = TaskStatus.allCases.flatMap { visible($0) }.map(\.id)
            if let a = flat.firstIndex(of: from), let b = flat.firstIndex(of: task.id) { selection = Set(flat[min(a, b)...max(a, b)]) }
        } else {
            selection = [task.id]
        }
        cursor = task.id
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        let mods = press.modifiers
        let cols = TaskStatus.allCases.map { visible($0).map(\.id) }
        switch press.key {
        case .upArrow, .downArrow, .leftArrow, .rightArrow:
            if mods.contains(.option) && mods.contains(.command) && (press.key == .leftArrow || press.key == .rightArrow) {
                shiftSelected(press.key == .rightArrow ? 1 : -1)
                return .handled
            }
            guard let from = cursor, let c = cols.firstIndex(where: { $0.contains(from) }), let r = cols[c].firstIndex(of: from) else {
                guard let first = cols.first(where: { !$0.isEmpty })?.first else { return .handled }
                cursor = first; selection = [first]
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
            if let next { cursor = next; selection = [next] }
            return .handled
        case .return:
            guard let cursor, let task = project.tasks.first(where: { $0.id == cursor }) else { return .ignored }
            editing = task
            return .handled
        case .delete where mods.contains(.command):
            deleting = project.tasks.filter { selection.contains($0.id) }
            return .handled
        case .escape:
            selection = []
            return .handled
        default:
            return .ignored
        }
    }

    /// ⌥⌘→ and ⌥⌘←: every selected card goes one column on, each column's cards together and in their order.
    private func shiftSelected(_ delta: Int) {
        let all = TaskStatus.allCases
        for (i, status) in all.enumerated() {
            let ids = Set(project.tasks.filter { $0.status == status && selection.contains($0.id) }.map(\.id))
            let to = i + delta
            if !ids.isEmpty, all.indices.contains(to) { moveTasks(ids, to: all[to]) }
        }
    }

    private func save(_ edited: TaskItem, from original: TaskItem, send: Bool) {
        // Looked up again, and only what the sheet changed is written: an agent may have moved the task meanwhile.
        if let i = project.tasks.firstIndex(where: { $0.id == edited.id }) {
            project.tasks[i].title = edited.title
            project.tasks[i].detail = edited.detail
            project.tasks[i].sendWith = edited.sendWith
            project.tasks[i].priority = edited.priority
            project.tasks[i].labels = edited.labels
            if edited.status != original.status { project.tasks[i].status = edited.status }
        } else {
            project.tasks.append(edited)
        }
        if send { sendToDev(edited) }
    }

    /// Starts a `claude` session in a new terminal with the task as its prompt, then moves the card to In dev.
    private func sendToDev(_ task: TaskItem) {
        guard let index = project.tasks.firstIndex(where: { $0.id == task.id }),
              terminals.startClaude(in: project, prompt: task.prompt, with: task.sendWith ?? project.sendWith ?? "") != nil else { return }
        project.tasks[index].status = .dev
        project.tasks[index].source = "Sent to claude"
    }

    private func tint(_ status: TaskStatus) -> Color {
        switch status {
        case .inbox: Theme.blue
        case .ready: Theme.secondary
        case .dev: Theme.accent
        case .review: Theme.purple
        case .done: Theme.green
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
                Button { editing = TaskItem(title: "", status: status) } label: {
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

    private func card(for task: TaskItem) -> some View {
        TaskCard(task: task, selected: selection.contains(task.id), onSend: { sendToDev(task) })
            .background(GeometryReader { g in Color.clear.onAppear { heights[task.id] = g.size.height }.onChange(of: g.size.height) { heights[task.id] = $0 } })
            .onTapGesture(count: 2) { editing = task }
            .onTapGesture { click(task) }
            // A card in the selection drags all of it; ids as text, so text from elsewhere matches no task.
            .onDrag {
                let ids = project.tasks.map(\.id).filter { targets(task).contains($0) }
                return NSItemProvider(object: ids.map(\.uuidString).joined(separator: ",") as NSString)
            }
            .contextMenu {
                Button("Edit…") { editing = task }
                if task.status == .inbox || task.status == .ready { Button("Send to dev") { sendToDev(task) } }
                Divider()
                ForEach(TaskStatus.allCases) { status in
                    Button("Move to \(status.title)") { moveTasks(targets(task), to: status) }
                }
                Divider()
                Button("Delete…", role: .destructive) { deleting = project.tasks.filter { targets(task).contains($0.id) } }
            }
    }
}
