import SwiftUI

/// Shown on a task in "From agents": accept it into the backlog or ready, decline it with an optional reason, or
/// cancel it as a duplicate of another task.
struct TaskTriageBar: View {
    @Binding var project: Project
    let id: UUID
    @State private var declining = false
    @State private var reason = ""
    @State private var duplicating = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down").font(.system(size: 12)).foregroundStyle(Theme.blue)
            Text("Filed by an agent. Triage it:").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            Spacer()
            Menu("Accept") {
                Button("Into Backlog") { project.tasks.accept(id, into: .backlog) }
                Button("Into Ready") { project.tasks.accept(id, into: .ready) }
            } primaryAction: { project.tasks.accept(id, into: .backlog) }
                .menuStyle(.borderlessButton).fixedSize().help("Accept into Backlog; the arrow offers Ready")
            Button("Decline…") { reason = ""; declining = true }.buttonStyle(ArchButton())
            Button("Duplicate of…") { duplicating = true }.buttonStyle(ArchButton())
                .popover(isPresented: $duplicating) {
                    TaskPicker(project: project, title: "Duplicate of", allowed: { $0.id != id }) { project.tasks.markDuplicate(id, of: $0) }
                }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Theme.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .alert("Decline this task?", isPresented: $declining) {
            TextField("Reason (optional)", text: $reason)
            Button("Decline", role: .destructive) { project.tasks.decline(id, reason: reason) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It moves to Canceled. The reason is kept in its activity.")
        }
    }
}
