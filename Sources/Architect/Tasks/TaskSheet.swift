import SwiftUI

/// Edits a task, or fills in a new one: title, description, column and how it is sent to dev. Works on a copy, so
/// nothing changes until Save.
struct TaskSheet: View {
    let isNew: Bool
    let project: Project
    /// The edited copy, and whether to send it to dev right away.
    let onSave: (TaskItem, Bool) -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var task: TaskItem
    @State private var detail: String
    @State private var labels: String
    @State private var preview = false
    @State private var deleting = false
    @State private var dropping = false
    @FocusState private var inTitle: Bool

    init(task: TaskItem, isNew: Bool, project: Project, onSave: @escaping (TaskItem, Bool) -> Void, onDelete: @escaping () -> Void) {
        self.isNew = isNew; self.project = project; self.onSave = onSave; self.onDelete = onDelete
        _task = State(initialValue: task)
        _detail = State(initialValue: task.detail ?? "")
        _labels = State(initialValue: task.labels.joined(separator: ", "))
    }

    private var title: String { task.title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save(send: Bool = false) {
        guard !title.isEmpty else { return }
        var t = task
        t.title = title
        let d = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        t.detail = d.isEmpty ? nil : d
        t.labels = TaskText.labels(labels)
        onSave(t, send)
        dismiss()
    }

    /// Dropped files and images become paths in the description, which Claude reads as attachments.
    private func attach(_ providers: [NSItemProvider]) {
        Task {
            let paths = await DropFiles.paths(providers, claude: true)
            if !paths.isEmpty { detail += (detail.isEmpty || detail.hasSuffix("\n") ? "" : "\n") + paths.joined(separator: "\n") + "\n" }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(isNew ? "New task" : "Title", text: $task.title)
                .textFieldStyle(.plain).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.primary)
                .focused($inTitle).onSubmit { save() }
                .accessibilityLabel("Title")
            HStack(spacing: 18) {
                option("Column") {
                    Picker("Column", selection: $task.status) { ForEach(TaskStatus.allCases) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                }
                option("Send to dev with") {
                    SendWithMenu(selection: $task.sendWith, root: project.activePath, inherited: project.sendWith ?? "")
                }
                option("Priority") {
                    Picker("Priority", selection: $task.priority) { ForEach(TaskPriority.allCases) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                }
                Spacer()
            }
            option("Labels") {
                TextField("comma, separated", text: $labels).textFieldStyle(.roundedBorder).font(.system(size: 12)).accessibilityLabel("Labels")
                let used = TaskText.labels(labels).map { $0.lowercased() }
                let offered = project.tasks.allLabels.filter { !used.contains($0.lowercased()) }
                Menu("Existing") {
                    ForEach(offered, id: \.self) { name in
                        Button(name) { labels = (TaskText.labels(labels) + [name]).joined(separator: ", ") }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize().disabled(offered.isEmpty)
            }
            HStack(alignment: .firstTextBaseline) {
                Text("Description").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                Picker("", selection: $preview) { Text("Edit").tag(false); Text("Preview").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("Edit or preview the description")
                Spacer()
                Text("Drop files or images on this sheet to add their paths.").font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
            Group {
                if preview {
                    ScrollView {
                        Text(TaskText.markdown(detail.isEmpty ? "Nothing to preview." : detail)).font(.system(size: 13)).foregroundStyle(Theme.terminalText)
                            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(10)
                    }
                } else {
                    TextEditor(text: $detail)
                        .font(.system(size: 13)).foregroundStyle(Theme.terminalText)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 5).padding(.vertical, 8)
                        .accessibilityLabel("Description")
                }
            }
            .frame(maxHeight: .infinity)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(dropping ? Theme.accent : Theme.line, lineWidth: 1).allowsHitTesting(false))
            HStack(spacing: 8) {
                if !isNew {
                    Button("Delete…", role: .destructive) { deleting = true }.buttonStyle(ArchButton())
                    Text(task.source + " · " + task.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ArchButton()).keyboardShortcut(.cancelAction)
                if task.status == .inbox || task.status == .ready {
                    Button("Save and Send to Dev") { save(send: true) }.buttonStyle(ArchButton())
                        .keyboardShortcut(.return, modifiers: [.command, .shift]).help("Save and send to dev (⇧⌘↩)")
                        .disabled(title.isEmpty)
                }
                // Command-Return, because plain Return is a new line in the description.
                Button("Save") { save() }.buttonStyle(ArchButton(primary: true))
                    .keyboardShortcut(.return, modifiers: .command).help("Save (⌘↩)")
                    .disabled(title.isEmpty)
            }
        }
        .padding(18)
        .frame(minWidth: 560, idealWidth: 720, maxWidth: .infinity, minHeight: 440, idealHeight: 600, maxHeight: .infinity)
        .background(Theme.card)
        .onDrop(of: DropFiles.types, isTargeted: $dropping) { attach($0); return true }
        .onAppear { if isNew { inTitle = true } }
        .confirmationDialog("Delete \u{201C}\(title)\u{201D}?", isPresented: $deleting) {
            Button("Delete", role: .destructive) { onDelete(); dismiss() }
        } message: { Text("This can't be undone.") }
    }

    private func option(_ name: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            control()
        }
    }
}
