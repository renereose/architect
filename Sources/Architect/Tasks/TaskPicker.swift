import SwiftUI

/// Picks another task of the project, by id or title: for a parent, a relation or "Duplicate of".
struct TaskPicker: View {
    let project: Project
    let title: String
    /// Which tasks may be picked.
    let allowed: (TaskItem) -> Bool
    let onPick: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var shown: [TaskItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return project.tasks.filter { allowed($0) && (q.isEmpty || project.ref($0).localizedCaseInsensitiveContains(q) || $0.title.localizedCaseInsensitiveContains(q)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
            TextField("Id or title", text: $query).archField()
                .onSubmit { if let first = shown.first { pick(first.id) } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(shown.prefix(100)) { t in
                        Button { pick(t.id) } label: {
                            HStack(spacing: 8) {
                                Text(project.ref(t)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary)
                                Text(t.title).font(.system(size: 12)).foregroundStyle(Theme.primary).lineLimit(1)
                                Spacer(minLength: 0)
                                Text(t.status.title).font(.system(size: 10)).foregroundStyle(Theme.secondary)
                            }
                            .padding(.horizontal, 6).padding(.vertical, 4).hoverRow()
                        }
                        .buttonStyle(.plain)
                    }
                    if shown.isEmpty { Text("No task to pick.").font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(6) }
                }
            }
            .frame(height: 240)
        }
        .padding(12).frame(width: 380)
    }

    private func pick(_ id: UUID) {
        onPick(id)
        dismiss()
    }
}
