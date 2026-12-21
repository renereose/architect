import SwiftUI

/// Docker data: what no project claims, then each project's, with "Remove unused…".
struct StorageDockerView: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    @State private var confirming = false
    @State private var error: String?

    var body: some View {
        let claimed = store.projects.map { (title: $0.name, items: (disk.reports[$0.id]?.items ?? []).filter { [.image, .volume, .container].contains($0.kind) }) }
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack {
                if let note = disk.dockerNote { Text(note).font(.ui(.body)).foregroundStyle(Theme.accent) }
                Spacer()
                Button("Remove unused…") { confirming = true }.disabled(disk.scanning).help("Stopped containers, dangling images and build cache")
            }
            StorageGroups(groups: [(title: "Not claimed by any project", items: disk.unclaimed)] + claimed, roots: store.projects.map(\.path), empty: "No Docker data found.")
        }
        .confirmationDialog("Remove unused Docker data?", isPresented: $confirming) {
            Button("Remove unused", role: .destructive) { Task { error = await disk.removeUnusedDocker(projects: store.projects) } }
        } message: { Text("Removes stopped containers, dangling images and the build cache. Volumes and tagged images stay.") }
        .alert("Could not remove unused Docker data", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }
}
