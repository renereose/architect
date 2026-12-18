import SwiftUI

/// One task in full, in place of the board: title edited in place, the description as markdown with an edit and
/// preview switch, activity with a comment field, and its properties beside. A new task is a draft in the same view
/// until Create.
struct TaskDetail: View {
    @Binding var project: Project
    @Binding var task: TaskItem
    let isDraft: Bool
    let onBack: () -> Void
    /// Draft only: put it on the board, and whether to send it to dev right away.
    var onCreate: (Bool) -> Void = { _ in }
    let onStatus: (TaskStatus) -> Void
    let onOpen: (UUID) -> Void
    let onAddSubtask: () -> Void
    let onSend: () -> Void
    let onSession: (TaskSession) -> Void
    let sessionName: (String) -> String?
    let onDelete: () -> Void
    @State private var title = ""
    @State private var detail = ""
    @State private var editing = false
    @State private var deleting = false
    @State private var dropping = false
    @FocusState private var inTitle: Bool
    @FocusState private var inDetail: Bool

    private var hasAgent: Bool { task.assignee != nil && task.assignee != TaskItem.me }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if task.status == .inbox && !isDraft { TaskTriageBar(project: $project, id: task.id) }
                        TextField(isDraft ? "Task title" : "Title", text: $title, axis: .vertical)
                            .textFieldStyle(.plain).font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.primary)
                            .focused($inTitle).onSubmit(commitTitle).accessibilityLabel("Title")
                        description
                        if !isDraft {
                            TaskActivityView(activity: task.activity) { text in
                                task.activity.append(TaskActivity(date: Date(), who: "you", what: "commented", comment: text))
                            }
                            .padding(.top, 8)
                        }
                    }
                    .padding(20).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
                }
                Rectangle().fill(Theme.line).frame(width: 1)
                ScrollView {
                    TaskProperties(project: $project, task: $task, isDraft: isDraft, onStatus: onStatus, onOpen: { commitAll(); onOpen($0) },
                                   onAddSubtask: { commitAll(); onAddSubtask() }, onSend: { commitAll(); onSend() }, onSession: onSession, sessionName: sessionName)
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: 280)
            }
        }
        .background(Theme.card)
        .onAppear {
            title = task.title; detail = task.detail ?? ""; editing = isDraft || task.detail == nil
            if isDraft { inTitle = true }
        }
        .onChange(of: task.title) { _, new in if !inTitle { title = new } }
        .onChange(of: task.detail) { _, new in if !inDetail { detail = new ?? "" } }
        .onChange(of: inTitle) { _, now in if !now { commitTitle() } }
        .onChange(of: inDetail) { _, now in if !now { commitDetail() } }
        .onDisappear(perform: commitAll)
        .confirmationDialog("Delete \(project.ref(task)) \u{201C}\(task.title)\u{201D}?", isPresented: $deleting) {
            Button("Delete", role: .destructive) { onDelete() }
        } message: { Text("This can't be undone. Its number is not given again.") }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { commitAll(); onBack() } label: {
                Label("Board", systemImage: "chevron.left").font(.system(size: 12))
            }
            .buttonStyle(.plain).foregroundStyle(Theme.secondary).keyboardShortcut(.cancelAction).help(isDraft ? "Discard (Esc)" : "Back to the board (Esc)")
            Text(isDraft ? "New task" : project.ref(task)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.secondary)
            if !isDraft, project.tasks.isBlocked(task.id) {
                Label("Blocked", systemImage: "nosign").font(.system(size: 11)).foregroundStyle(Theme.error)
            }
            Spacer()
            if isDraft {
                if hasAgent {
                    Button("Create and Send to Dev") { commitAll(); onCreate(true) }.buttonStyle(ArchButton())
                        .keyboardShortcut(.return, modifiers: [.command, .shift]).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Button("Create") { commitAll(); onCreate(false) }.buttonStyle(ArchButton(primary: true))
                    .keyboardShortcut(.return, modifiers: .command).help("Create (⌘↩)").disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            } else {
                if project.tasks.sendCheck(task.id) != .notOpen {
                    Button("Send to Dev") { commitAll(); onSend() }.buttonStyle(ArchButton())
                        .keyboardShortcut(.return, modifiers: [.command, .shift]).help("Start Claude on it (⇧⌘↩)")
                }
                IconButton("trash", "Delete…") { deleting = true }
            }
        }
        .padding(.horizontal, 16).frame(height: 44)
    }

    private var description: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Description").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                Picker("", selection: Binding(get: { editing }, set: { if !$0 { commitDetail() }; editing = $0 })) {
                    Text("Edit").tag(true); Text("Preview").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("Edit or preview the description")
                Spacer()
                if editing { Text("Drop files or images here to add their paths.").font(.system(size: 11)).foregroundStyle(Theme.secondary) }
            }
            Group {
                if editing {
                    TextEditor(text: $detail)
                        .font(.system(size: 13)).foregroundStyle(Theme.terminalText)
                        .scrollContentBackground(.hidden).focused($inDetail)
                        .padding(.horizontal, 5).padding(.vertical, 8)
                        .frame(minHeight: 180)
                        .accessibilityLabel("Description")
                } else {
                    Text(TaskText.markdown(detail.isEmpty ? "No description." : detail)).font(.system(size: 13))
                        .foregroundStyle(detail.isEmpty ? Theme.secondary : Theme.terminalText)
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(10)
                        .onTapGesture(count: 2) { editing = true }
                }
            }
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(dropping ? Theme.accent : Theme.line, lineWidth: 1).allowsHitTesting(false))
            .onDrop(of: DropFiles.types, isTargeted: $dropping) { attach($0); return true }
        }
    }

    private func commitTitle() {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, t != task.title { task.title = String(t.prefix(300)) }
    }

    private func commitDetail() {
        let d = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let new: String? = d.isEmpty ? nil : d
        if new != task.detail { task.detail = new }
    }

    private func commitAll() { commitTitle(); commitDetail() }

    /// Dropped files and images become paths in the description, which Claude reads as attachments.
    private func attach(_ providers: [NSItemProvider]) {
        Task {
            let paths = await DropFiles.paths(providers, claude: true)
            guard !paths.isEmpty else { return }
            detail += (detail.isEmpty || detail.hasSuffix("\n") ? "" : "\n") + paths.joined(separator: "\n") + "\n"
            editing = true
            commitDetail()
        }
    }
}
