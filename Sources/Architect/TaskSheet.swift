import SwiftUI

/// Edits a task's title and description. Works on a copy, so nothing changes until Save.
struct TaskSheet: View {
    let onSave: (String, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var detail: String

    init(task: TaskItem, onSave: @escaping (String, String?) -> Void) {
        self.onSave = onSave
        _title = State(initialValue: task.title)
        _detail = State(initialValue: task.detail ?? "")
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !trimmedTitle.isEmpty else { return }
        let d = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(trimmedTitle, d.isEmpty ? nil : d)
        dismiss()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Title", text: $title).archField().onSubmit(save)
            Text("Description").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
            TextEditor(text: $detail)
                .font(.system(size: 13)).foregroundStyle(Theme.terminalText)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 5).padding(.vertical, 8)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
                .accessibilityLabel("Description")
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ArchButton()).keyboardShortcut(.cancelAction)
                // Command-Return, because plain Return is a new line in the description.
                Button("Save", action: save).buttonStyle(ArchButton(primary: true))
                    .keyboardShortcut(.return, modifiers: .command).help("Save (⌘↩)")
                    .disabled(trimmedTitle.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 560, height: 420)
        .background(Theme.card)
    }
}
