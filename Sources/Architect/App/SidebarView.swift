import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var disk: DiskModel
    @State private var showingStorage = false
    @Binding var selection: Project.ID?
    @Binding var tab: ProjectTab
    let addProject: () -> Void
    @AppStorage("sidebar") private var shown = true

    /// The footer: free space, what can be cleaned, a capacity bar; opens the Storage sheet.
    private var storageRow: some View {
        let total = max(StorageScan.totalBytes(), 1), low = Double(disk.free) / Double(total) < 0.1
        let clean = disk.cleanable.reduce(Int64(0)) { $0 + $1.bytes }
        func text(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
        return Button { showingStorage = true } label: {
            VStack(spacing: Space.xs) {
                HStack(spacing: Space.m) {
                    Image(systemName: "internaldrive").font(.ui(.caption))
                    Text("Storage").layoutPriority(1)
                    Spacer(minLength: Space.s)
                    Text("\(text(disk.free)) free" + (clean > 0 ? " · \(text(clean)) to clean" : "")).lineLimit(1).truncationMode(.tail)
                }
                .font(.ui(.caption)).foregroundStyle(Theme.secondary).lineLimit(1)
                Rectangle().fill(Theme.line).frame(height: 3).overlay(alignment: .leading) {
                    GeometryReader { g in
                        Rectangle().fill(low ? Theme.accent : Theme.secondary).frame(width: g.size.width * CGFloat(max(total - disk.free, 0)) / CGFloat(total))
                    }
                }
            }
            .padding(.horizontal, Space.m).padding(.vertical, Space.s)
        }
        .buttonStyle(RowStyle()).help("Developer storage on this Mac")
        .padding(.leading, Space.m).padding(.trailing, Space.xxs).padding(.vertical, Space.m)
        .sheet(isPresented: $showingStorage) { StorageView().environmentObject(disk).environmentObject(store) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.xxs) {
                Spacer()
                IconButton("sidebar.left", "Hide sidebar (⌘B)") { shown = false }
                Menu {
                    Button("Add Project Folder…", action: addProject)
                    Button("Pair Another Computer…") { Remote.shared.pairing = true }
                } label: { Image(systemName: "plus").font(.ui(.body)).foregroundStyle(Theme.secondary) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: Height.small, height: Height.small)
                    .help("Add a project folder or another computer").accessibilityLabel("Add")
            }
            .padding(.horizontal, Space.m).frame(height: Theme.barHeight).padding(.bottom, Space.xs)
            .background(WindowDragArea())
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    SidebarProjects(selection: $selection, tab: $tab)
                    ForEach(Remote.shared.computers) { RemoteSection(computer: $0, tab: $tab) }
                }
                .padding(.leading, Space.m).padding(.trailing, Space.xxs).padding(.vertical, Space.xs)
            }
            storageRow
        }
    }
}
