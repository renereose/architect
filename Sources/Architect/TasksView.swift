import SwiftUI

struct TasksView: View {
    @EnvironmentObject private var terminals: Terminals
    @Binding var project: Project
    @State private var newTitle = ""
    @State private var editing: TaskItem?
    @State private var deleting: TaskItem?
    @State private var target: TaskStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("New task", text: $newTitle)
                    .archField()
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(trimmedTitle.isEmpty)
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
            TaskSheet(task: task) { title, detail in
                // Looked up again: an agent may have moved the task while the sheet was open.
                guard let index = project.tasks.firstIndex(where: { $0.id == task.id }) else { return }
                project.tasks[index].title = title
                project.tasks[index].detail = detail
            }
        }
        .confirmationDialog("Delete \u{201C}\(deleting?.title ?? "")\u{201D}?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { task in
            Button("Delete", role: .destructive) { project.tasks.removeAll { $0.id == task.id } }
        } message: { _ in Text("This can't be undone.") }
    }

    private var trimmedTitle: String {
        newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func add() {
        guard !trimmedTitle.isEmpty else { return }
        project.tasks.append(TaskItem(title: trimmedTitle))
        newTitle = ""
    }

    private func move(_ task: TaskItem, to status: TaskStatus) {
        guard let index = project.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        project.tasks[index].status = status
    }

    /// Starts a `claude` session in a new terminal with the task as its prompt, then moves the card to In dev.
    private func sendToDev(_ task: TaskItem) {
        guard let index = project.tasks.firstIndex(where: { $0.id == task.id }),
              terminals.startClaude(in: project, prompt: task.prompt) != nil else { return }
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
        let tasks = project.tasks.filter { $0.status == status }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(tint(status)).frame(width: 7, height: 7)
                Text(status.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.primary)
                Text("\(tasks.count)").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                Spacer()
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
            Text(task.source).font(.system(size: 11)).foregroundStyle(Theme.secondary)
            if task.status == .inbox || task.status == .ready {
                Button("Send to dev") { sendToDev(task) }.buttonStyle(ArchButton(primary: true)).padding(.top, 2)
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
            Divider()
            ForEach(TaskStatus.allCases) { status in
                Button("Move to \(status.title)") { move(task, to: status) }
            }
            Divider()
            Button("Delete…", role: .destructive) { deleting = task }
        }
    }
}
