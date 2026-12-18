import SwiftUI

/// The board's settings: the key in front of task ids. Changing it renames every id, as in Linear; numbers stay.
struct TaskKeyPopover: View {
    @Binding var project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Task ids").font(.ui(.body, .semibold)).foregroundStyle(Theme.primary)
            HStack(spacing: Space.s) {
                TextField("Key", text: $key).archField().frame(width: 90).onSubmit(save).accessibilityLabel("Task id key")
                Text("-\(project.lastNumber.map { $0 + 1 } ?? 1)").font(.mono(.large)).foregroundStyle(Theme.secondary)
            }
            Text("Two to five letters. Every task's id follows a new key; numbers stay.").font(.ui(.caption)).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ArchButton())
                Button("Save", action: save).buttonStyle(ArchButton(primary: true)).disabled(Project.cleanKey(key) == nil)
            }
        }
        .padding(Space.l).frame(width: 260)
        .onAppear { key = project.taskKey }
    }

    private func save() {
        guard let k = Project.cleanKey(key) else { return }
        if k != project.key { project.key = k }
        dismiss()
    }
}
