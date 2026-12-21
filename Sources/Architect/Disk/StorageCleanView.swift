import SwiftUI

/// "Clean all…": the safe-to-remove rows with a checkbox each, and one button that moves the ticked ones to the Trash.
struct StorageCleanView: View {
    @EnvironmentObject private var disk: DiskModel
    @Environment(\.dismiss) private var dismiss
    let items: [DiskItem]
    let roots: [String]
    @State private var unticked: Set<String> = []
    @State private var running = false
    @State private var errors: [String] = []

    private func text(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
    private var chosen: [DiskItem] { items.filter { !unticked.contains($0.id) } }

    var body: some View {
        let total = chosen.reduce(0) { $0 + $1.bytes }
        VStack(spacing: 0) {
            Text("Clean all").font(.ui(.title, .semibold)).foregroundStyle(Theme.primary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.xxl).padding(.vertical, Space.xl)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items.sorted { $0.bytes > $1.bytes }) { i in
                        Toggle(isOn: Binding(get: { !unticked.contains(i.id) }, set: { if $0 { unticked.remove(i.id) } else { unticked.insert(i.id) } })) {
                            HStack(spacing: Space.l) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(i.name).font(.mono(.large)).foregroundStyle(Theme.primary).lineLimit(1).truncationMode(.middle)
                                    Text(i.detail).font(.ui(.caption)).foregroundStyle(Theme.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(text(i.bytes)).font(.mono(.body)).foregroundStyle(Theme.secondary)
                            }
                        }
                        .toggleStyle(.checkbox).disabled(running)
                        .padding(.horizontal, Space.xxl).padding(.vertical, Space.s)
                    }
                }
            }
            if !errors.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Could not remove:").font(.ui(.caption, .semibold)).foregroundStyle(Theme.error)
                    ForEach(errors, id: \.self) { Text($0).font(.ui(.caption)).foregroundStyle(Theme.error).textSelection(.enabled) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.xxl).padding(.vertical, Space.m)
            }
            HStack {
                Spacer()
                if running { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Move \(text(total)) to the Trash") { run() }
                    .buttonStyle(ArchButton(primary: true)).disabled(running || chosen.isEmpty)
            }
            .padding(.horizontal, Space.xxl).padding(.vertical, Space.xl)
        }
        .frame(width: 640, height: 520).background(Theme.bg)
    }

    private func run() {
        running = true; errors = []
        let list = chosen
        Task {
            let e = await disk.removeAll(list, roots: roots)
            running = false
            if e.isEmpty { dismiss() } else { errors = e }
        }
    }
}
