import SwiftUI

/// Folders picked to become projects, before they are added.
struct NewProjects: Identifiable {
    let id = UUID()
    let urls: [URL]

    /// The picked folders that are not projects yet, or nil when all of them are.
    @MainActor init?(_ picked: [URL], in store: Store) {
        urls = picked.filter { url in !store.projects.contains { $0.path == url.path } }
        if urls.isEmpty { return nil }
    }
}

/// Asks which Claude command new projects use, before they are added: adding one connects it to that command's
/// account at once. Cancel adds nothing.
struct AddProjectView: View {
    let new: NewProjects
    /// Called with the projects once they are added.
    let added: ([Project.ID]) -> Void
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var command = ""

    private var cleaned: String? { ClaudeCommand.clean(command) }

    private func add() {
        guard let cleaned else { return }
        added(new.urls.map { store.addProject(at: $0, claude: cleaned.isEmpty ? nil : cleaned) })
        dismiss()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(new.urls.count == 1 ? "Add \(new.urls[0].lastPathComponent)" : "Add \(new.urls.count) projects")
                    .font(.ui(.title, .semibold)).foregroundStyle(Theme.primary)
                Text(new.urls.count == 1 ? new.urls[0].path.abbreviatingHome : new.urls.map(\.lastPathComponent).joined(separator: ", "))
                    .font(.ui(.body)).foregroundStyle(Theme.secondary).lineLimit(2).truncationMode(.middle)
            }
            ClaudeCommandField(command: $command, onSubmit: add)
            Text("You can change this later in the project’s settings.").font(.ui(.body)).foregroundStyle(Theme.secondary)
            HStack(spacing: Space.m) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ArchButton()).keyboardShortcut(.cancelAction)
                Button("Add") { add() }.buttonStyle(ArchButton(primary: true)).keyboardShortcut(.defaultAction).disabled(cleaned == nil)
            }
        }
        .padding(Space.xl)
        .frame(width: 460)
        .background(Theme.card)
    }
}
