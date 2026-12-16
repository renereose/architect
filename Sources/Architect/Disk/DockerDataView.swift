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
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Docker data").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.primary)
                Text(size(all)).font(.system(size: 13, design: .monospaced)).foregroundStyle(Theme.secondary)
                Spacer()
                if let note = disk.dockerNote { Text(note).font(.system(size: 12)).foregroundStyle(Theme.accent) }
                if disk.scanning { ProgressView().controlSize(.small) }
                Button("Rescan") { disk.scan(projects: store.projects) }.disabled(disk.scanning)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    section("Not claimed by any project", disk.unclaimed, largest, roots)
                    ForEach(claimed, id: \.project.id) { section($0.project.name, $0.items, largest, roots) }
                }
                .padding(.bottom, 24)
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
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primary)
                Spacer()
                Text(size(items)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 6)
            ForEach(items.sorted { $0.bytes > $1.bytes }) { DiskRow(item: $0, largest: largest, roots: roots) }
        }
    }
}
