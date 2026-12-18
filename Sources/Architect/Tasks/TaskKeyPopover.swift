import SwiftUI

/// The board's settings: the key in front of task ids. Changing it renames every id, as in Linear; numbers stay.
struct TaskKeyPopover: View {
    @Binding var project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Task ids").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.primary)
            HStack(spacing: 6) {
                TextField("Key", text: $key).archField().frame(width: 90).onSubmit(save).accessibilityLabel("Task id key")
                Text("-\(project.lastNumber.map { $0 + 1 } ?? 1)").font(.system(size: 13, design: .monospaced)).foregroundStyle(Theme.secondary)
            }
            Text("Two to five letters. Every task's id follows a new key; numbers stay.").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ArchButton())
                Button("Save", action: save).buttonStyle(ArchButton(primary: true)).disabled(Project.cleanKey(key) == nil)
            }
        }
        .padding(14).frame(width: 260)
        .onAppear { key = project.taskKey }
    }

    private func save() {
        guard let k = Project.cleanKey(key) else { return }
        if k != project.key { project.key = k }
        dismiss()
    }
}
