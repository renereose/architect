import SwiftUI

/// Rows in cards, one card per group, largest group first, each card's rows largest first (12, then "Show all N").
struct StorageGroups: View {
    let groups: [(title: String, items: [DiskItem])]
    let roots: [String]
    var columns = 1
    var empty = "Nothing found."
    @State private var expanded: Set<String> = []

    private static let limit = 12

    /// Rows grouped by a key, the groups ordered by their total.
    static func grouped(_ items: [DiskItem], by key: (DiskItem) -> String) -> [(title: String, items: [DiskItem])] {
        Dictionary(grouping: items, by: key).map { (title: $0.key, items: $0.value) }
            .sorted { $0.items.reduce(0) { $0 + $1.bytes } > $1.items.reduce(0) { $0 + $1.bytes } }
    }

    var body: some View {
        let live = groups.filter { !$0.items.isEmpty }
        if live.isEmpty {
            EmptyState("tray", empty).frame(maxWidth: .infinity, minHeight: 220)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.xl, alignment: .top), count: columns), spacing: Space.xl) {
                ForEach(live, id: \.title) { card($0.title, $0.items) }
            }
        }
    }

    private func card(_ title: String, _ items: [DiskItem]) -> some View {
        let sorted = items.sorted { $0.bytes > $1.bytes }, largest = sorted.first?.bytes ?? 0
        let shown = expanded.contains(title) ? sorted : Array(sorted.prefix(Self.limit))
        return StorageCard(title, subtitle: "\(items.count) \(items.count == 1 ? "item" : "items")", total: items.reduce(0) { $0 + $1.bytes }) {
            VStack(spacing: 0) {
                ForEach(shown) { DiskRow(item: $0, largest: largest, roots: roots, inset: 0, bar: columns == 1) }
                if sorted.count > Self.limit, !expanded.contains(title) {
                    Button("Show all \(sorted.count)") { expanded.insert(title) }.buttonStyle(LinkStyle()).padding(.top, Space.s)
                }
            }
        }
    }
}

/// Caches, Versions, Claude, Other and App caches: the rows of one section in cards.
struct StorageSectionPane: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    let kind: StorageViewKind

    var body: some View {
        let rows = kind.items(disk, store.projects), roots = store.projects.map(\.path)
        switch kind {
        case .caches:
            StorageGroups(groups: StorageGroups.grouped(rows) { $0.detail }, roots: roots, columns: 2, empty: "No developer caches found.")
        case .versions:
            StorageGroups(groups: StorageGroups.grouped(rows) { $0.detail }, roots: roots, columns: 2, empty: "No runtimes or toolchains found.")
        case .claude:
            let gone = rows.filter { $0.detail.contains("no longer exists") }
            StorageGroups(groups: [("Folders that no longer exist", gone), ("Other folders", rows.filter { !$0.detail.contains("no longer exists") })],
                          roots: roots, empty: "No Claude data outside your projects.")
        default:
            StorageGroups(groups: [(kind.rawValue, rows)], roots: roots, empty: "Nothing large found here.")
        }
    }
}
