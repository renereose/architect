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
        VStack(alignment: .leading, spacing: Space.m) {
            Text(title).font(.ui(.body, .semibold)).foregroundStyle(Theme.secondary)
            TextField("Id or title", text: $query).archField()
                .onSubmit { if let first = shown.first { pick(first.id) } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.xxs) {
                    ForEach(shown.prefix(100)) { t in
                        Button { pick(t.id) } label: {
                            HStack(spacing: Space.m) {
                                Text(project.ref(t)).font(.mono(.caption)).foregroundStyle(Theme.secondary)
                                Text(t.title).font(.ui(.body)).foregroundStyle(Theme.primary).lineLimit(1)
                                Spacer(minLength: 0)
                                Text(t.status.title).font(.ui(.tiny)).foregroundStyle(Theme.secondary)
                            }
                            .padding(.horizontal, Space.s).padding(.vertical, Space.xs)
                        }
                        .buttonStyle(RowStyle())
                    }
                    if shown.isEmpty { Text("No task to pick.").font(.ui(.body)).foregroundStyle(Theme.secondary).padding(Space.s) }
                }
            }
            .frame(height: 240)
        }
        .padding(Space.l).frame(width: 380)
    }

    private func pick(_ id: UUID) {
        onPick(id)
        dismiss()
    }
}
