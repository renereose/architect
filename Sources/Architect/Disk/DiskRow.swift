import SwiftUI

/// One line of the Disk tab: name, kind, a bar relative to the largest row, size, and a menu.
struct DiskRow: View {
    @EnvironmentObject private var disk: DiskModel
    let item: DiskItem
    let largest: Int64
    let roots: [String]
    @State private var confirming = false
    @State private var error: String?

    private var size: String { ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file) }
    private var verb: String {
        switch item.removal {
        case .trash: return "Move to Trash…"
        case .buildCache: return "Prune build cache…"
        default: return "Delete…"
        }
    }
    private var warning: String {
        switch item.removal {
        case .trash: return "Moves it to the Trash."
        case .volume: return "Deletes the volume and the data in it. This cannot be undone."
        case .buildCache: return "Deletes all unused build cache."
        default: return "Deletes it from Docker."
        }
    }

    var body: some View {
        HStack(spacing: Space.l) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(item.path == nil ? .ui(.large) : .mono(.large))
                    .foregroundStyle(Theme.primary).lineLimit(1).truncationMode(.middle)
                Text(item.detail).font(.ui(.caption)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Rectangle().fill(Theme.line).frame(width: 140, height: 4).overlay(alignment: .leading) {
                Rectangle().fill(Theme.accent).frame(width: 140 * CGFloat(item.bytes) / CGFloat(max(largest, 1)), height: 4)
            }
            Text(size).font(.mono(.body)).foregroundStyle(Theme.secondary).frame(width: 72, alignment: .trailing)
            Menu { actions } label: { Image(systemName: "ellipsis").foregroundStyle(Theme.secondary) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24)
                .help("Actions").accessibilityLabel("Actions for \(item.name)")
        }
        .padding(.horizontal, Space.xxl).padding(.vertical, Space.s)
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
        if let p = item.path {
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
        }
        if item.removal != .none {
            Button(verb, role: .destructive) { confirming = true }
        }
    }
}
