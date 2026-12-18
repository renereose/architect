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
        VStack(alignment: .leading, spacing: 14) {
            row("Status") {
                Menu {
                    ForEach(TaskStatus.allCases) { s in Button(s.title) { onStatus(s) } }
                } label: { Text(task.status.title) }
                    .menuStyle(.borderlessButton).fixedSize()
            }
            row("Priority") {
                Picker("Priority", selection: $task.priority) { ForEach(TaskPriority.allCases) { Text($0.title).tag($0) } }
                    .labelsHidden().fixedSize()
            }
            row("Assignee") {
                VStack(alignment: .leading, spacing: 6) {
                    TaskAssigneeMenu(assignee: $task.assignee, root: project.activePath)
                    if !isDraft, task.assignee != nil, task.assignee != TaskItem.me, project.tasks.sendCheck(task.id) != .notOpen {
                        Button("Send to dev") { onSend() }.buttonStyle(ArchButton(primary: true))
                    }
                    if task.status == .dev, let s = task.session {
                        let live = sessionName(s.id)
                        Button { onSession(s) } label: {
                            Label(live ?? s.name, systemImage: "terminal").font(.system(size: 12)).lineLimit(1)
                        }
                        .buttonStyle(.plain).foregroundStyle(live == nil ? Theme.secondary : Theme.accent).disabled(live == nil)
                        .help(live == nil ? "That terminal has ended" : "Go to the terminal working on it")
                    }
                }
            }
            row("Labels") {
                VStack(alignment: .leading, spacing: 4) {
                    TextField("comma, separated", text: $labels).textFieldStyle(.roundedBorder).font(.system(size: 12))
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
                Picker("Estimate", selection: $task.estimate) {
                    Text("None").tag(Int?.none)
                    ForEach(TaskItem.estimates, id: \.self) { Text("\($0) point\($0 == 1 ? "" : "s")").tag(Int?.some($0)) }
                }
                .labelsHidden().fixedSize()
            }
            if !project.cycleList.isEmpty {
                row("Cycle") {
                    Picker("Cycle", selection: $task.cycle) {
                        Text("None").tag(UUID?.none)
                        ForEach(project.cycleList) { Text($0.name).tag(UUID?.some($0.id)) }
                    }.labelsHidden().fixedSize()
                }
            }
            if let milestones = project.milestones, !milestones.isEmpty {
                row("Milestone") {
                    Picker("Milestone", selection: $task.milestone) {
                        Text("None").tag(UUID?.none)
                        ForEach(milestones) { Text($0.name).tag(UUID?.some($0.id)) }
                    }.labelsHidden().fixedSize()
                }
            }
            row("Due date") {
                if let due = task.dueDate {
                    HStack(spacing: 4) {
                        DatePicker("Due date", selection: Binding(get: { due }, set: { task.dueDate = Calendar.current.startOfDay(for: $0) }),
                                   displayedComponents: .date).labelsHidden().fixedSize()
                        IconButton("xmark", "Remove the due date") { task.dueDate = nil }
                    }
                } else {
                    Button("Set due date") { task.dueDate = Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: Date())) }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
            }
            row("Parent") {
                HStack(spacing: 4) {
                    if let p = task.parent, let parent = project.tasks.task(p) {
                        link(parent)
                        IconButton("xmark", "Remove the parent") { task.parent = nil }
                    } else {
                        Button("Set parent") { pickingParent = true }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.secondary)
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
            VStack(alignment: .leading, spacing: 3) {
                Text("Created " + task.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                Text(task.source).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                if !isDraft { Text("Updated " + task.updatedAt.formatted(.relative(presentation: .named))).font(.system(size: 11)).foregroundStyle(Theme.secondary) }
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
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(project.tasks.links(of: task.id).enumerated()), id: \.offset) { _, l in
                    HStack(spacing: 4) {
                        Text(l.kind.title).font(.system(size: 11)).foregroundStyle(l.kind == .blockedBy && !l.task.status.isClosed ? Theme.error : Theme.secondary)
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
            VStack(alignment: .leading, spacing: 4) {
                ForEach(subs) { s in
                    HStack(spacing: 4) {
                        Image(systemName: s.status == .done ? "checkmark.circle.fill" : s.status == .canceled ? "xmark.circle" : "circle")
                            .font(.system(size: 10)).foregroundStyle(s.status == .done ? Theme.green : Theme.secondary)
                        link(s)
                    }
                }
                Button("Add sub-task") { onAddSubtask() }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
        }
    }

    /// Another task, by id and title; opens it.
    private func link(_ t: TaskItem) -> some View {
        Button { onOpen(t.id) } label: {
            HStack(spacing: 4) {
                Text(project.ref(t)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary)
                Text(t.title).font(.system(size: 12)).foregroundStyle(Theme.primary).lineLimit(1).strikethrough(t.status == .canceled)
            }
        }
        .buttonStyle(.plain).help("Open \(project.ref(t))")
    }

    private func row(_ name: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
            content()
        }
    }
}
