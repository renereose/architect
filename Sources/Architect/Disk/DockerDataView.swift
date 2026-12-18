import SwiftUI

/// All Docker data on this machine, opened from the sidebar's footer: first what no project claims, then what
/// each project claims.
struct DockerDataView: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    private func docker(_ p: Project) -> [DiskItem] {
        (disk.reports[p.id]?.items ?? []).filter { [.image, .volume, .container].contains($0.kind) }
    }

    var body: some View {
        let claimed = store.projects.map { (project: $0, items: docker($0)) }.filter { !$0.items.isEmpty }
        let all = disk.unclaimed + claimed.flatMap(\.items)
        let largest = all.map(\.bytes).max() ?? 0
        let roots = store.projects.map(\.path)
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                Text("Docker data").font(.ui(.title, .semibold)).foregroundStyle(Theme.primary)
                Text(size(all)).font(.mono(.large)).foregroundStyle(Theme.secondary)
                Spacer()
                if let note = disk.dockerNote { Text(note).font(.ui(.body)).foregroundStyle(Theme.accent) }
                if disk.scanning { ProgressView().controlSize(.small) }
                Button("Rescan") { disk.scan(projects: store.projects) }.disabled(disk.scanning)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Space.xxl).padding(.vertical, Space.xl)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    section("Not claimed by any project", disk.unclaimed, largest, roots)
                    ForEach(claimed, id: \.project.id) { section($0.project.name, $0.items, largest, roots) }
                }
                .padding(.bottom, Space.xxl)
            }
        }
        .frame(width: 900, height: 640)
        .background(Theme.bg)
    }

    private func size(_ items: [DiskItem]) -> String {
        ByteCountFormatter.string(fromByteCount: items.reduce(0) { $0 + $1.bytes }, countStyle: .file)
    }

    @ViewBuilder private func section(_ title: String, _ items: [DiskItem], _ largest: Int64, _ roots: [String]) -> some View {
        if !items.isEmpty {
            HStack {
                Text(title).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                Spacer()
                Text(size(items)).font(.mono(.body)).foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, Space.xxl).padding(.top, Space.xl).padding(.bottom, Space.s)
            ForEach(items.sorted { $0.bytes > $1.bytes }) { DiskRow(item: $0, largest: largest, roots: roots) }
        }
    }
}
