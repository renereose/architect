import SwiftUI

/// Worktrees of the projects, one card per project, with "Check again" and "Remove merged…".
struct StorageWorktreesView: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    @State private var checking = false

    var body: some View {
        let rows = disk.machine.filter { $0.section == StorageSection.worktrees }
        let groups = Dictionary(grouping: rows) { $0.owner ?? "" }
            .sorted { $0.value.reduce(0) { $0 + $1.bytes } > $1.value.reduce(0) { $0 + $1.bytes } }
        if groups.isEmpty {
            EmptyState("arrow.triangle.branch", "No other worktrees found for your projects.", loading: checking,
                       action: ("Check again", { check() })).frame(maxWidth: .infinity, minHeight: 260)
        } else {
            VStack(spacing: Space.xl) {
                ForEach(groups, id: \.key) { g in
                    StorageWorktreeGroup(owner: g.key, name: store.projects.first { $0.path == g.key }?.name ?? URL(fileURLWithPath: g.key).lastPathComponent,
                                         rows: g.value, checking: checking, check: check)
                }
            }
        }
    }

    private func check() {
        guard !checking else { return }
        checking = true
        Task { await disk.recheckWorktrees(projects: store.projects); checking = false }
    }
}

/// One project's worktrees as a card.
private struct StorageWorktreeGroup: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    let owner: String
    let name: String
    let rows: [DiskItem]
    let checking: Bool
    let check: () -> Void
    @State private var confirming = false
    @State private var errors: [String] = []

    private func text(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    var body: some View {
        let merged = rows.filter { $0.merged == true }, mergedBytes = merged.reduce(0) { $0 + $1.bytes }
        let sorted = rows.sorted { $0.bytes > $1.bytes }
        StorageCard(name, icon: "arrow.triangle.branch", subtitle: "\(rows.count) \(rows.count == 1 ? "worktree" : "worktrees") · \((owner as NSString).abbreviatingWithTildeInPath)",
                    total: rows.reduce(0) { $0 + $1.bytes }) {
            HStack(spacing: Space.s) {
                if checking { ProgressView().controlSize(.small) }
                Button("Check again", action: check).disabled(checking).help("Look at the worktrees again and see which are already in main")
                Button("Remove merged…") { confirming = true }.disabled(merged.isEmpty)
                    .help(merged.isEmpty ? "No worktree here is fully in main" : "Remove the worktrees whose commits are all in main")
            }
        } content: {
            VStack(spacing: 0) {
                ForEach(sorted) { StorageWorktreeRow(item: $0, largest: sorted.first?.bytes ?? 0, roots: store.projects.map(\.path)) }
            }
        }
        .confirmationDialog("Remove \(merged.count) merged \(merged.count == 1 ? "worktree" : "worktrees") (\(text(mergedBytes)))?", isPresented: $confirming) {
            Button("Remove \(merged.count) \(merged.count == 1 ? "worktree" : "worktrees")", role: .destructive) {
                let list = merged, roots = store.projects.map(\.path)
                Task { errors = await disk.removeAll(list, roots: roots) }
            }
        } message: { Text("All their commits are in main and nothing is uncommitted. Branches are kept.") }
        .alert("Could not remove everything", isPresented: Binding(get: { !errors.isEmpty }, set: { if !$0 { errors = [] } })) {
            Button("OK") {}
        } message: { Text(errors.joined(separator: "\n")) }
    }
}
