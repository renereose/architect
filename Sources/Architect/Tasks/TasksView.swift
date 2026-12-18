import SwiftUI

struct TasksView: View {
    @EnvironmentObject private var terminals: Terminals
    @Binding var project: Project
    @AppStorage("tab") private var tab: ProjectTab = .tasks
    @State private var editing: TaskItem?
    @State private var deleting: TaskItem?
    @State private var target: TaskStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button("New task") { editing = TaskItem(title: "") }.buttonStyle(ArchButton(primary: true))
                Spacer()
                Text("Send to dev with").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                SendWithMenu(selection: Binding(get: { project.sendWith ?? "" }, set: { project.sendWith = ($0 ?? "").isEmpty ? nil : $0 }),
                             root: project.activePath, claude: project.claude)
            }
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
        }
        .padding(16)
        .sheet(item: $editing) { task in
            TaskSheet(task: task, isNew: !project.tasks.contains { $0.id == task.id }, project: project,
                      onSave: { save($0, from: task, send: $1) }, onDelete: { project.tasks.removeAll { $0.id == task.id } })
        }
        .confirmationDialog("Delete \u{201C}\(deleting?.title ?? "")\u{201D}?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { task in
            Button("Delete", role: .destructive) { project.tasks.removeAll { $0.id == task.id } }
        } message: { _ in Text("This can't be undone.") }
    }

    private func save(_ edited: TaskItem, from original: TaskItem, send: Bool) {
        // Looked up again, and only what the sheet changed is written: an agent may have moved the task meanwhile.
        if let i = project.tasks.firstIndex(where: { $0.id == edited.id }) {
            project.tasks[i].title = edited.title
            project.tasks[i].detail = edited.detail
            project.tasks[i].sendWith = edited.sendWith
            if edited.status != original.status { project.tasks[i].status = edited.status }
        } else {
            project.tasks.append(edited)
        }
        if send { sendToDev(edited) }
    }

    private func move(_ task: TaskItem, to status: TaskStatus) {
        guard let index = project.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        project.tasks[index].status = status
    }

    /// Starts a `claude` session in a new terminal with the task as its prompt, then moves the card to In dev.
    private func sendToDev(_ task: TaskItem) {
        guard let index = project.tasks.firstIndex(where: { $0.id == task.id }),
              terminals.startClaude(in: project, prompt: task.prompt, with: task.sendWith ?? project.sendWith ?? "",
                                    name: task.title, task: task.id) != nil else { return }
        project.tasks[index].status = .dev
        project.tasks[index].source = "Sent to \(project.claude)"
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
        let tasks = project.tasks.filter { $0.status == status }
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
                VStack(spacing: 8) { ForEach(tasks) { card(for: $0) } }
            }
        }
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.window, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent, lineWidth: target == status ? 1.5 : 0))
        // A card carries its task's id as text, so text dragged in from elsewhere matches no task and is refused.
        .dropDestination(for: String.self) { ids, _ in
            guard let task = project.tasks.first(where: { ids.contains($0.id.uuidString) }) else { return false }
            move(task, to: status)
            return true
        } isTargeted: { over in
            if over { target = status } else if target == status { target = nil }
        }
    }

    private func card(for task: TaskItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(task.title).font(.system(size: 13)).foregroundStyle(Theme.primary)
            if let detail = task.detail, !task.isPlanStep {  // every step of a plan would preview the same lines
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.terminalText).lineLimit(3)
            }
            Text(task.source + (task.sendWith.map { " · " + SendWith.label($0) } ?? "")).font(.system(size: 11)).foregroundStyle(Theme.secondary)
            if task.status == .inbox || task.status == .ready {
                Button("Send to dev") { sendToDev(task) }.buttonStyle(ArchButton(primary: true)).padding(.top, 2)
            } else if task.status != .done, let c = project.session(for: task.id) {
                let open = terminals.isOpen(c)
                Button(open ? "Show terminal" : "Resume") { if terminals.resume(c, in: project) != nil { tab = .sessions } }
                    .buttonStyle(ArchButton()).padding(.top, 2)
                    .help(open ? "Show the terminal Claude works on this task in" : "Open Claude's session on this task again (\(c.command) --resume)")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { editing = task }
        .draggable(task.id.uuidString)
        .help(task.detail ?? "")
        .contextMenu {
            Button("Edit…") { editing = task }
            if let c = project.session(for: task.id) {
                Button(terminals.isOpen(c) ? "Show Terminal" : "Resume Claude Session") { if terminals.resume(c, in: project) != nil { tab = .sessions } }
            }
            Divider()
            ForEach(TaskStatus.allCases) { status in
                Button("Move to \(status.title)") { move(task, to: status) }
            }
            Divider()
            Button("Delete…", role: .destructive) { deleting = task }
        }
    }
}
