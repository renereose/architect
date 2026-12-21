import SwiftUI

/// Build folders of repositories outside the projects: the folders searched, an age filter, then the rows by ecosystem.
struct StorageBuildView: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    @State private var folders = Preferences.shared[.storageScanFolders]
    /// Build folders not changed for this many days; 0 shows all.
    @State private var idleDays = 0

    private var rows: [DiskItem] {
        let all = disk.machine.filter { $0.section == StorageSection.build }
        guard idleDays > 0 else { return all }
        return all.filter { $0.changed.map { Date().timeIntervalSince($0) > Double(idleDays) * 86_400 } ?? true }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            controls
            StorageGroups(groups: StorageGroups.grouped(rows) { $0.detail.components(separatedBy: " · ").first ?? $0.detail }, roots: store.projects.map(\.path),
                          empty: idleDays > 0 ? "No build folders untouched for that long." : "No build folders found.")
        }
    }

    private var controls: some View {
        // The folders the projects sit in are searched by themselves; the chosen ones can be taken out again.
        let searched = StorageScan.searchFolders(chosen: folders, projects: store.projects.map(\.path))
        return HStack(spacing: Space.s) {
            ForEach(searched, id: \.self) { f in
                HStack(spacing: Space.xs) {
                    Text((f as NSString).abbreviatingWithTildeInPath).font(.mono(.caption)).lineLimit(1).truncationMode(.middle)
                    if folders.contains(f) {
                        Button { setFolders(folders.filter { $0 != f }) } label: { Image(systemName: "xmark").font(.ui(.glyph)) }
                            .buttonStyle(.plain).help("Stop searching this folder").accessibilityLabel("Remove \(f)")
                    }
                }
                .foregroundStyle(Theme.primary).padding(.horizontal, Space.m).frame(height: Height.small)
                .background(Theme.selected, in: RoundedRectangle(cornerRadius: Radius.s))
                .help(folders.contains(f) ? f : "Searched because a project is in it")
            }
            Button("Add folder…") { choose() }
            Spacer()
            Picker("Not changed in", selection: $idleDays) {
                Text("any time").tag(0); Text("30 days").tag(30); Text("90 days").tag(90); Text("a year").tag(365)
            }
            .fixedSize()
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        panel.prompt = "Search"
        guard panel.runModal() == .OK else { return }
        var list = folders
        for u in panel.urls where !list.contains(u.path) { list.append(u.path) }
        setFolders(list)
    }

    private func setFolders(_ list: [String]) {
        folders = list
        Preferences.shared[.storageScanFolders] = list
        disk.scanMachine(projects: store.projects, force: true)
    }
}
