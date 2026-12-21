import SwiftUI

/// The overview at the top of the Storage sheet: three figures, the whole volume as one stacked bar, and the largest ecosystems.
struct StorageDashboard: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    /// Called with a section name when its legend entry is clicked.
    let select: (String) -> Void

    static let docker = "Docker"
    private var names: [String] { StorageSection.order + [Self.docker] }
    private static let colors: [String: () -> Color] = [
        StorageSection.caches: { Theme.blue }, StorageSection.build: { Theme.orange }, StorageSection.versions: { Theme.purple },
        StorageSection.claude: { Theme.accent }, StorageSection.other: { Theme.yellow }, StorageSection.apps: { Theme.teal },
        StorageDashboard.docker: { Theme.green },
    ]

    private func bytes(_ items: [DiskItem]) -> Int64 { items.reduce(0) { $0 + $1.bytes } }
    private func text(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    private var dockerItems: [DiskItem] {
        disk.unclaimed + store.projects.flatMap { (disk.reports[$0.id]?.items ?? []).filter { [.image, .volume, .container].contains($0.kind) } }
    }
    private func total(_ name: String) -> Int64 {
        name == Self.docker ? bytes(dockerItems) : bytes(disk.machine.filter { $0.section == name })
    }

    var body: some View {
        let volume = max(StorageScan.totalBytes(), 1)
        let parts = names.map { (name: $0, bytes: total($0)) }
        let found = parts.reduce(0) { $0 + $1.bytes }
        let used = max(volume - disk.free, 0)
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack(alignment: .top, spacing: Space.xxl) {
                figure(text(disk.free), "free of \(text(volume))")
                figure(text(found), "developer storage found")
                figure(text(bytes(disk.cleanable)), "can be cleaned safely")
                Spacer()
            }
            bar(parts, volume: volume, other: max(used - found, 0))
            legend(parts)
            ecosystems
        }
        .padding(.horizontal, Space.xxl).padding(.vertical, Space.xl)
    }

    private func figure(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.ui(.hero, .semibold)).foregroundStyle(Theme.primary)
            Text(caption).font(.ui(.caption)).foregroundStyle(Theme.secondary)
        }
    }

    private func color(_ name: String) -> Color { Self.colors[name]?() ?? Theme.secondary }

    private func bar(_ parts: [(name: String, bytes: Int64)], volume: Int64, other: Int64) -> some View {
        GeometryReader { geo in
            let w = geo.size.width, scale = w / CGFloat(volume)
            HStack(spacing: 0) {
                ForEach(parts.filter { $0.bytes > 0 }, id: \.name) { p in
                    Rectangle().fill(color(p.name)).frame(width: max(p.bytes > 0 ? 1 : 0, CGFloat(p.bytes) * scale))
                        .help("\(p.name): \(text(p.bytes))")
                }
                Rectangle().fill(Theme.line).frame(width: CGFloat(other) * scale).help("Everything else: \(text(other))")
                Spacer(minLength: 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.s))
            .overlay(RoundedRectangle(cornerRadius: Radius.s).stroke(Theme.line, lineWidth: 1))
            .help("Free: \(text(disk.free))")
        }
        .frame(height: 14)
        .accessibilityElement(children: .ignore).accessibilityLabel("Volume: \(text(disk.free)) free of \(text(volume))")
    }

    private func legend(_ parts: [(name: String, bytes: Int64)]) -> some View {
        FlowLayout(spacing: Space.l) {
            ForEach(parts, id: \.name) { p in
                Button { select(p.name) } label: {
                    HStack(spacing: Space.xs) {
                        Circle().fill(color(p.name)).frame(width: 8, height: 8)
                        Text(p.name).foregroundStyle(Theme.primary)
                        Text(text(p.bytes)).font(.mono(.caption)).foregroundStyle(Theme.secondary)
                    }
                    .font(.ui(.caption)).padding(.vertical, 2).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Go to \(p.name)")
            }
        }
    }

    /// Caches, build folders and versions grouped by the part of the detail before " · ".
    @ViewBuilder private var ecosystems: some View {
        let rows = disk.machine.filter { [StorageSection.caches, StorageSection.build, StorageSection.versions].contains($0.section ?? "") }
        let groups = Dictionary(grouping: rows) { $0.detail.components(separatedBy: " · ").first ?? $0.detail }
            .map { (name: $0.key, bytes: bytes($0.value)) }.sorted { $0.bytes > $1.bytes }.prefix(6)
        if let top = groups.first {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("By ecosystem").font(.ui(.body, .semibold)).foregroundStyle(Theme.primary)
                ForEach(Array(groups), id: \.name) { g in
                    HStack(spacing: Space.l) {
                        Text(g.name).font(.ui(.caption)).foregroundStyle(Theme.primary).lineLimit(1).frame(width: 120, alignment: .leading)
                        Rectangle().fill(Theme.line).frame(height: 4).overlay(alignment: .leading) {
                            GeometryReader { geo in
                                Rectangle().fill(Theme.accent).frame(width: geo.size.width * CGFloat(g.bytes) / CGFloat(max(top.bytes, 1)))
                            }
                        }
                        Text(text(g.bytes)).font(.mono(.caption)).foregroundStyle(Theme.secondary).frame(width: 72, alignment: .trailing)
                    }
                }
            }
        }
    }
}

/// Lays children out in rows that wrap.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? 800, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (i, p) in arrange(bounds.width, subviews).origins.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (origins: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, maxX: CGFloat = 0
        var origins: [CGPoint] = []
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing; row = max(row, size.height); maxX = max(maxX, x - spacing)
        }
        return (origins, CGSize(width: maxX, height: y + row))
    }
}
