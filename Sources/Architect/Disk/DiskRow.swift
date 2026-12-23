import SwiftUI

/// One line of the Disk tab: name, kind, a bar relative to the largest row, size, and a menu.
struct DiskRow: View {
    @EnvironmentObject private var disk: DiskModel
    let item: DiskItem
    let largest: Int64
    let roots: [String]
    /// Horizontal padding; cards pass 0.
    var inset = Space.xxl
    /// Whether the size bar is drawn.
    var bar = true
    /// A small coloured pill before the size.
    var badge: (text: String, color: Color)?
    @State private var confirming = false
    @State private var error: String?

    private var size: String { ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file) }
    private var verb: String {
        switch item.removal {
        case .trash: return "Move to Trash…"
        case .buildCache: return "Prune build cache…"
        case .simRuntime, .simUnavailable: return "Delete…"
        case .worktree: return "Remove worktree…"
        default: return "Delete…"
        }
    }
    private var warning: String {
        switch item.removal {
        case .trash:
            if item.cost == .reinstall { return "Moves it to the Trash. You will have to install it again." }
            if item.section == StorageSection.other || item.section == StorageSection.apps { return "Architect does not know this folder. It moves to the Trash." }
            return "Moves it to the Trash."
        case .simRuntime, .simUnavailable: return "Deletes the simulator runtime. It can be downloaded again in Xcode."
        case .worktree: return "Runs git worktree remove. A worktree with changes is refused."
        case .volume: return "Deletes the volume and the data in it. This cannot be undone."
        case .buildCache: return "Deletes all unused build cache."
        default: return "Deletes it from Docker."
        }
    }

    private var detail: String {
        var d = item.detail
        switch item.cost {
        case .downloadsAgain: d += " · Downloads again"
        case .rebuilds: d += " · Rebuilds"
        case .reinstall: d += " · Has to be installed again"
        case nil: break
        }
        if let c = item.changed { d += " · changed \(c.formatted(.relative(presentation: .named)))" }
        return d
    }

    var body: some View {
        HStack(spacing: Space.l) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(item.path == nil ? .ui(.large) : .mono(.large))
                    .foregroundStyle(Theme.primary).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.ui(.caption)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let badge {
                Text(badge.text).font(.ui(.tiny, .medium)).foregroundStyle(badge.color).lineLimit(1)
                    .padding(.horizontal, Space.s).padding(.vertical, 2)
                    .background(badge.color.opacity(0.15), in: RoundedRectangle(cornerRadius: Radius.s))
            }
            if bar {
                Rectangle().fill(Theme.line).frame(width: 140, height: 4).overlay(alignment: .leading) {
                    Rectangle().fill(Theme.accent).frame(width: 140 * CGFloat(item.bytes) / CGFloat(max(largest, 1)), height: 4)
                }
            }
            Text(size).font(.mono(.body)).foregroundStyle(Theme.secondary).frame(width: 72, alignment: .trailing)
            Menu { actions } label: { Image(systemName: "ellipsis").foregroundStyle(Theme.secondary) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24)
                .help("Actions").accessibilityLabel("Actions for \(item.name)")
        }
        .padding(.horizontal, inset).padding(.vertical, Space.s)
        .contentShape(Rectangle())
        .contextMenu { actions }
        .confirmationDialog("\(verb.replacingOccurrences(of: "…", with: "")) \(item.name) (\(size))?", isPresented: $confirming) {
            Button(verb.replacingOccurrences(of: "…", with: ""), role: .destructive) {
                Task { error = await disk.remove(item, roots: roots) }
            }
        } message: { Text(warning) }
        .alert("Could not remove \(item.name)", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    @ViewBuilder private var actions: some View {
        if let p = item.path, Far.at(p) == nil {
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
        }
        if item.removal != .none {
            Button(verb, role: .destructive) { confirming = true }
        }
    }
}
