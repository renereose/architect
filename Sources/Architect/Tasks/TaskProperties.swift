import SwiftUI

/// The column beside a task: its fields, then (once it exists) its parent, relations and sub-tasks.
struct TaskProperties: View {
    @Binding var project: Project
    @Binding var task: TaskItem
    /// Not yet on the board: relations and sub-tasks wait until it is.
    let isDraft: Bool
    let onStatus: (TaskStatus) -> Void
    let onOpen: (UUID) -> Void
    let onAddSubtask: () -> Void
    let onSend: () -> Void
    let onSession: (TaskSession) -> Void
    /// The live name of a terminal session, nil when it has ended.
    let sessionName: (String) -> String?
    @State private var labels = ""
    @State private var picking: TaskLinkKind?
    @State private var pickingParent = false
    @FocusState private var inLabels: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            row("Status") {
                Menu {
                    ForEach(TaskStatus.allCases) { s in Button(s.title) { onStatus(s) } }
                } label: { Text(task.status.title) }
                    .menuStyle(.borderlessButton).fixedSize()
            }
            row("Priority") {
                choice($task.priority, TaskPriority.allCases.map { ($0.title, $0) })
            }
            row("Assignee") {
                VStack(alignment: .leading, spacing: Space.s) {
                    TaskAssigneeMenu(assignee: $task.assignee, root: project.activePath, claude: project.claude)
                    if !isDraft, task.assignee != nil, task.assignee != TaskItem.me, project.tasks.sendCheck(task.id) != .notOpen {
                        Button("Send to dev") { onSend() }.buttonStyle(ArchButton(primary: true))
                    }
                    if task.status == .dev || task.status == .review, let s = task.session {
                        let live = sessionName(s.id)
                        let claude = live == nil ? project.session(for: task.id) : nil
                        Button { onSession(s) } label: {
                            Label(live ?? (claude == nil ? s.name : "Resume \(s.name)"), systemImage: live == nil && claude != nil ? "arrow.clockwise" : "terminal")
                                .font(.ui(.body)).lineLimit(1)
                        }
                        .buttonStyle(LinkStyle(tint: live == nil && claude == nil ? Theme.secondary : Theme.accent)).disabled(live == nil && claude == nil)
                        .help(live != nil ? "Go to the terminal working on it"
                              : claude.map { "Its terminal has ended. Opens Claude's session on it again (\($0.command) --resume)." } ?? "That terminal has ended")
                    }
                }
            }
            row("Labels") {
                VStack(alignment: .leading, spacing: Space.xs) {
                    TextField("comma, separated", text: $labels).textFieldStyle(.roundedBorder).font(.ui(.body))
                        .focused($inLabels).onSubmit(commitLabels).accessibilityLabel("Labels")
                    let used = task.labels.map { $0.lowercased() }
                    let offered = project.tasks.allLabels.filter { !used.contains($0.lowercased()) }
                    if !offered.isEmpty {
                        Menu("Add existing") { ForEach(offered, id: \.self) { name in Button(name) { task.labels.append(name) } } }
                            .menuStyle(.borderlessButton).fixedSize()
                    }
                }
            }
            row("Estimate") {
                choice($task.estimate, [("None", Int?.none)] + TaskItem.estimates.map { ("\($0) point\($0 == 1 ? "" : "s")", Int?.some($0)) })
            }
            if !project.cycleList.isEmpty {
                row("Cycle") {
                    choice($task.cycle, [("None", UUID?.none)] + project.cycleList.map { ($0.name, UUID?.some($0.id)) })
                }
            }
            if let milestones = project.milestones, !milestones.isEmpty {
                row("Milestone") {
                    choice($task.milestone, [("None", UUID?.none)] + milestones.map { ($0.name, UUID?.some($0.id)) })
                }
            }
            row("Due date") {
                if let due = task.dueDate {
                    HStack(spacing: Space.xs) {
                        DatePicker("Due date", selection: Binding(get: { due }, set: { task.dueDate = Calendar.current.startOfDay(for: $0) }),
                                   displayedComponents: .date).labelsHidden().fixedSize()
                        IconButton("xmark", "Remove the due date") { task.dueDate = nil }
                    }
                } else {
                    Button("Set due date") { task.dueDate = Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: Date())) }
                        .buttonStyle(LinkStyle()).font(.ui(.body))
                }
            }
            row("Parent") {
                HStack(spacing: Space.xs) {
                    if let p = task.parent, let parent = project.tasks.task(p) {
                        link(parent)
                        IconButton("xmark", "Remove the parent") { task.parent = nil }
                    } else {
                        Button("Set parent") { pickingParent = true }.buttonStyle(LinkStyle()).font(.ui(.body))
                    }
                }
                .popover(isPresented: $pickingParent) {
                    TaskPicker(project: project, title: "Parent task", allowed: { isDraft ? $0.id != task.id : project.tasks.canSetParent($0.id, of: task.id) }) { task.parent = $0 }
                }
            }
            if !isDraft {
                relations
                subtasks
            }
            Divider()
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Created " + task.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.ui(.caption)).foregroundStyle(Theme.secondary)
                Text(task.source).font(.ui(.caption)).foregroundStyle(Theme.secondary).lineLimit(1)
                if !isDraft { Text("Updated " + task.updatedAt.formatted(.relative(presentation: .named))).font(.ui(.caption)).foregroundStyle(Theme.secondary) }
            }
        }
        .onAppear { labels = task.labels.joined(separator: ", ") }
        .onChange(of: task.labels) { _, new in labels = new.joined(separator: ", ") }
        .onChange(of: inLabels) { _, now in if !now { commitLabels() } }
        .onDisappear(perform: commitLabels)
    }

    private func commitLabels() {
        let parsed = TaskText.labels(labels)
        if parsed != task.labels { task.labels = parsed }
    }

    private var relations: some View {
        row("Relations") {
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(Array(project.tasks.links(of: task.id).enumerated()), id: \.offset) { _, l in
                    HStack(spacing: Space.xs) {
                        Text(l.kind.title).font(.ui(.caption)).foregroundStyle(l.kind == .blockedBy && !l.task.status.isClosed ? Theme.error : Theme.secondary)
                        link(l.task)
                        IconButton("xmark", "Remove this link") { project.tasks.unrelate(task.id, l.task.id) }
                    }
                }
                Menu("Add relation") {
                    ForEach([TaskLinkKind.blocks, .blockedBy, .related, .duplicateOf]) { k in Button(k.title + "…") { picking = k } }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .popover(item: $picking) { kind in
                    TaskPicker(project: project, title: kind.title, allowed: { $0.id != task.id }) { project.tasks.relate(task.id, kind, $0) }
                }
            }
        }
    }

    private var subtasks: some View {
        let subs = project.tasks.subtasks(of: task.id)
        return row(project.tasks.progress(of: task.id).map { "Sub-tasks \($0.done)/\($0.total)" } ?? "Sub-tasks") {
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(subs) { s in
                    HStack(spacing: Space.xs) {
                        Image(systemName: s.status == .done ? "checkmark.circle.fill" : s.status == .canceled ? "xmark.circle" : "circle")
                            .font(.ui(.tiny)).foregroundStyle(s.status == .done ? Theme.green : Theme.secondary)
                        link(s)
                    }
                }
                Button("Add sub-task") { onAddSubtask() }.buttonStyle(LinkStyle()).font(.ui(.body))
            }
        }
    }

    /// Another task, by id and title; opens it.
    private func link(_ t: TaskItem) -> some View {
        Button { onOpen(t.id) } label: {
            HStack(spacing: Space.xs) {
                Text(project.ref(t)).font(.mono(.caption)).foregroundStyle(Theme.secondary)
                Text(t.title).font(.ui(.body)).foregroundStyle(Theme.primary).lineLimit(1).strikethrough(t.status == .canceled)
            }
        }
        .buttonStyle(LinkStyle()).help("Open \(project.ref(t))")
    }

    /// A value picked from a menu, drawn like Status and Assignee: the name and a small arrow, no box.
    private func choice<T: Hashable>(_ value: Binding<T>, _ options: [(String, T)]) -> some View {
        Menu {
            ForEach(options, id: \.1) { title, v in
                Button { value.wrappedValue = v } label: { if v == value.wrappedValue { Label(title, systemImage: "checkmark") } else { Text(title) } }
            }
        } label: { Text(options.first { $0.1 == value.wrappedValue }?.0 ?? "None") }
        .menuStyle(.borderlessButton).fixedSize()
    }

    private func row(_ name: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(name).font(.ui(.caption, .semibold)).foregroundStyle(Theme.secondary)
            content()
        }
    }
}
