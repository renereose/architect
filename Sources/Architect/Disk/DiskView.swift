import SwiftUI

/// The Disk tab: what this project costs in disk space, largest first. Machine-wide Docker data is in DockerDataView.
struct DiskView: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    let project: Project

    private func sorted(_ items: [DiskItem]) -> [DiskItem] { items.sorted { $0.bytes > $1.bytes } }

    var body: some View {
        let report = disk.reports[project.id]
        let roots = store.projects.map(\.path)
        let largest = report?.items.map(\.bytes).max() ?? 0
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header(report)
                if let report {
                    ForEach(sorted(report.items)) { DiskRow(item: $0, largest: largest, roots: roots) }
                }
            }
            .padding(.bottom, Space.xxl)
        }
        .overlay { if report == nil { EmptyState("internaldrive", "Measuring this project's folders…", loading: true) } }
        .background(Theme.bg)
        .task(id: project.id) {
            if report.map({ Date().timeIntervalSince($0.scanned) > 600 }) ?? true { disk.scan(projects: store.projects) }
        }
    }

    private func header(_ report: DiskReport?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.l) {
            if let report {
                Text(ByteCountFormatter.string(fromByteCount: report.total, countStyle: .file))
                    .font(.ui(.hero, .semibold)).foregroundStyle(Theme.primary)
                Text("Scanned \(report.scanned.formatted(.relative(presentation: .named)))").font(.ui(.body)).foregroundStyle(Theme.secondary)
            } else {
                Text("Scanning…").font(.ui(.title)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            if let note = disk.dockerNote { Text(note).font(.ui(.body)).foregroundStyle(Theme.accent) }
            if disk.scanning { ProgressView().controlSize(.small) }
            Button("Rescan") { disk.scan(projects: store.projects) }.disabled(disk.scanning)
        }
        .padding(.horizontal, Space.xxl).padding(.vertical, Space.xl)
    }
}
