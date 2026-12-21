import SwiftUI

/// The first view: the dashboard figures and volume bar, then a card per other view that opens it when clicked.
struct StorageOverview: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    let select: (StorageViewKind) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            StorageDashboard { name in if let k = StorageViewKind(rawValue: name) { select(k) } }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: Space.xl, alignment: .top)], spacing: Space.xl) {
                ForEach(StorageViewKind.allCases.filter { $0 != .overview }) { card($0) }
            }
        }
    }

    private func card(_ kind: StorageViewKind) -> some View {
        let s = kind.summary(disk, store.projects), hint = kind.hint(disk)
        return Button { select(kind) } label: {
            StorageCard(kind.rawValue, icon: kind.icon, subtitle: "\(s.count) \(s.count == 1 ? "item" : "items")", total: s.bytes) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    if s.top.isEmpty { Text("Nothing here.").font(.ui(.caption)).foregroundStyle(Theme.secondary) }
                    ForEach(Array(s.top.enumerated()), id: \.offset) { _, r in
                        HStack(spacing: Space.m) {
                            Text(r.name).font(.ui(.caption)).foregroundStyle(Theme.primary).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: Space.m)
                            Text(ByteCountFormatter.string(fromByteCount: r.bytes, countStyle: .file)).font(.mono(.caption)).foregroundStyle(Theme.secondary)
                        }
                    }
                    Text(hint ?? " ").font(.ui(.caption)).foregroundStyle(Theme.green).padding(.top, Space.xs)
                }
            }
        }
        .buttonStyle(.plain).help("Open \(kind.rawValue)")
    }
}
