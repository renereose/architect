import SwiftUI

/// One card per project of Architect: its total, a bar by kind of storage, its worktrees, and its build folders to clean.
struct StorageProjectsView: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store

    var body: some View {
        if store.projects.isEmpty {
            EmptyState("folder", "No projects yet.").frame(maxWidth: .infinity, minHeight: 260)
        } else {
            VStack(spacing: Space.xl) {
                ForEach(store.projects.sorted { (disk.reports[$0.id]?.total ?? 0) > (disk.reports[$1.id]?.total ?? 0) }) { StorageProjectCard(project: $0) }
            }
        }
    }
}

/// A project's card in the Projects view.
private struct StorageProjectCard: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    let project: Project
    @State private var details = false
    @State private var confirming = false
    @State private var errors: [String] = []

    private static let kinds: [(name: String, color: () -> Color)] = [
        ("Build folders", { Theme.orange }), ("Git", { Theme.purple }), ("Worktrees", { Theme.blue }),
        ("Docker", { Theme.green }), ("Claude", { Theme.accent }), ("Other", { Theme.secondary }),
    ]

    private static func bucket(_ k: DiskItem.Kind) -> Int {
        switch k {
        case .folder: 0
        case .git: 1
        case .worktree: 2
        case .image, .volume, .container, .buildCache: 3
        case .transcripts, .temp: 4
        default: 5
        }
    }

    private func text(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    var body: some View {
        let items = disk.reports[project.id]?.items ?? []
        let parts = Self.kinds.indices.map { i in (i: i, bytes: items.filter { Self.bucket($0.kind) == i }.reduce(0) { $0 + $1.bytes }) }.filter { $0.bytes > 0 }
        let trees = disk.machine.filter { $0.section == StorageSection.worktrees && $0.owner == project.path }
        let inMain = trees.filter { $0.merged == true }.count
        let build = items.filter { $0.kind == .folder && $0.removal == .trash }
        let roots = store.projects.map(\.path), largest = items.map(\.bytes).max() ?? 0
        StorageCard(project.name, icon: "folder", subtitle: (project.path as NSString).abbreviatingWithTildeInPath, total: disk.reports[project.id]?.total) {
            Button("Clean build data…") { confirming = true }.disabled(build.isEmpty).help("Move this project's build folders and packages to the Trash")
        } content: {
            VStack(alignment: .leading, spacing: Space.l) {
                if parts.isEmpty {
                    Text(disk.reports[project.id] == nil ? "Not measured yet." : "Nothing measured here.").font(.ui(.caption)).foregroundStyle(Theme.secondary)
                } else {
                    GeometryReader { geo in
                        let total = CGFloat(max(parts.reduce(0) { $0 + $1.bytes }, 1))
                        HStack(spacing: 1) {
                            ForEach(parts, id: \.i) { p in
                                Rectangle().fill(Self.kinds[p.i].color()).frame(width: max(2, geo.size.width * CGFloat(p.bytes) / total))
                                    .help("\(Self.kinds[p.i].name): \(text(p.bytes))")
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: Radius.s))
                    }
                    .frame(height: 10).accessibilityHidden(true)
                    HStack(spacing: Space.l) {
                        ForEach(parts, id: \.i) { p in
                            HStack(spacing: Space.xs) {
                                Circle().fill(Self.kinds[p.i].color()).frame(width: 8, height: 8)
                                Text(Self.kinds[p.i].name).foregroundStyle(Theme.primary)
                                Text(text(p.bytes)).font(.mono(.caption)).foregroundStyle(Theme.secondary)
                            }
                            .font(.ui(.caption))
                        }
                    }
                }
                HStack {
                    if !trees.isEmpty {
                        Text("\(trees.count) \(trees.count == 1 ? "worktree" : "worktrees")" + (inMain > 0 ? " · \(inMain) already in main" : ""))
                            .font(.ui(.caption)).foregroundStyle(inMain > 0 ? Theme.green : Theme.secondary)
                    }
                    Spacer()
                    if !items.isEmpty {
                        Button(details ? "Hide details" : "Show details") { withAnimation(Motion.slow) { details.toggle() } }.buttonStyle(LinkStyle())
                    }
                }
                if details {
                    VStack(spacing: 0) {
                        ForEach(items.sorted { $0.bytes > $1.bytes }) { DiskRow(item: $0, largest: largest, roots: roots, inset: 0) }
                    }
                }
            }
        }
        .confirmationDialog("Move \(build.count) folders (\(text(build.reduce(0) { $0 + $1.bytes }))) to the Trash?", isPresented: $confirming) {
            Button("Move to Trash", role: .destructive) { Task { errors = await disk.removeAll(build, roots: roots) } }
        } message: { Text("Build folders and packages of this project. They are made again by the next build or install.") }
        .alert("Could not remove everything", isPresented: Binding(get: { !errors.isEmpty }, set: { if !$0 { errors = [] } })) {
            Button("OK") {}
        } message: { Text(errors.joined(separator: "\n")) }
    }
}
