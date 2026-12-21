import SwiftUI

/// One section of the Storage sheet: title, a line of explanation, count and total, then its rows largest first.
/// A section with more than 8 rows shows 8 and a "Show all" button. Groups give sub-headings (Docker).
struct StorageSectionView: View {
    let title: String
    let blurb: String
    let groups: [(title: String?, items: [DiskItem])]
    let roots: [String]
    var accessory: AnyView?
    var controls: AnyView?
    @State private var expanded: Set<String> = []

    private static let limit = 8

    init(_ title: String, _ blurb: String, items: [DiskItem], roots: [String], accessory: AnyView? = nil, controls: AnyView? = nil) {
        self.init(title, blurb, groups: [(nil, items)], roots: roots, accessory: accessory, controls: controls)
    }

    init(_ title: String, _ blurb: String, groups: [(title: String?, items: [DiskItem])], roots: [String], accessory: AnyView? = nil, controls: AnyView? = nil) {
        self.title = title; self.blurb = blurb; self.groups = groups; self.roots = roots; self.accessory = accessory; self.controls = controls
    }

    private func size(_ items: [DiskItem]) -> String {
        ByteCountFormatter.string(fromByteCount: items.reduce(0) { $0 + $1.bytes }, countStyle: .file)
    }

    var body: some View {
        let all = groups.flatMap(\.items)
        let largest = all.map(\.bytes).max() ?? 0
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                Text(title).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                Text("\(all.count) \(all.count == 1 ? "item" : "items")").font(.ui(.caption)).foregroundStyle(Theme.secondary)
                Spacer()
                accessory
                Text(size(all)).font(.mono(.body)).foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, Space.xxl).padding(.top, Space.xl)
            Text(blurb).font(.ui(.caption)).foregroundStyle(Theme.secondary)
                .padding(.horizontal, Space.xxl).padding(.top, 2).padding(.bottom, Space.s)
            controls
            ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                if !g.items.isEmpty { group(g.title, g.items, largest) }
            }
            if all.isEmpty {
                Text("Nothing found.").font(.ui(.caption)).foregroundStyle(Theme.secondary).padding(.horizontal, Space.xxl).padding(.vertical, Space.s)
            }
        }
    }

    @ViewBuilder private func group(_ name: String?, _ items: [DiskItem], _ largest: Int64) -> some View {
        let key = name ?? "", sorted = items.sorted { $0.bytes > $1.bytes }
        let shown = expanded.contains(key) ? sorted : Array(sorted.prefix(Self.limit))
        if let name {
            HStack {
                Text(name).font(.ui(.body, .semibold)).foregroundStyle(Theme.primary)
                Spacer()
                Text(size(items)).font(.mono(.caption)).foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, Space.xxl).padding(.top, Space.m).padding(.bottom, Space.xs)
        }
        ForEach(shown) { DiskRow(item: $0, largest: largest, roots: roots) }
        if sorted.count > Self.limit, !expanded.contains(key) {
            Button("Show all \(sorted.count)") { expanded.insert(key) }
                .buttonStyle(LinkStyle()).padding(.horizontal, Space.xxl).padding(.vertical, Space.xs)
        }
    }
}
