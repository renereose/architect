import SwiftUI

/// The Disk tab: what this project costs in disk space, largest first. Machine-wide Docker data is in StorageView.
struct DiskView: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    let project: Project
    @State private var confirmingClean = false
    @State private var errors: [String] = []

    private var buildRows: [DiskItem] { (disk.reports[project.id]?.items ?? []).filter { $0.kind == .folder && $0.removal == .trash } }

    private func sorted(_ items: [DiskItem]) -> [DiskItem] { items.sorted { $0.bytes > $1.bytes } }

    private var isFar: Bool { Far.at(project.path) != nil }
    /// Docker's data is divided over all of this Mac's projects; a paired computer measures one at a time.
    private func scan() { disk.scan(projects: isFar ? [project] : store.projects) }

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
            repeat {
                if disk.reports[project.id].map({ Date().timeIntervalSince($0.scanned) > 600 }) ?? true { scan() }
                await pollPause(10)
            } while isFar && !Task.isCancelled  // it may have been out of reach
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
            if let note = disk.dockerNote, !isFar { Text(note).font(.ui(.body)).foregroundStyle(Theme.accent) }
            if disk.scanning { ProgressView().controlSize(.small) }
            Button("Clean build data…") { confirmingClean = true }.disabled(buildRows.isEmpty)
            Button("Rescan", action: scan).disabled(disk.scanning)
        }
        .padding(.horizontal, Space.xxl).padding(.vertical, Space.xl)
        .confirmationDialog("Move \(buildRows.count) folders (\(ByteCountFormatter.string(fromByteCount: buildRows.reduce(0) { $0 + $1.bytes }, countStyle: .file))) to the Trash?", isPresented: $confirmingClean) {
            Button("Move to Trash", role: .destructive) {
                let rows = buildRows, roots = store.projects.map(\.path)
                Task { errors = await disk.removeAll(rows, roots: roots) }
            }
        } message: { Text("Build folders and packages of this project. They are made again by the next build or install.") }
        .alert("Could not remove everything", isPresented: Binding(get: { !errors.isEmpty }, set: { if !$0 { errors = [] } })) {
            Button("OK") {}
        } message: { Text(errors.joined(separator: "\n")) }
    }
}
