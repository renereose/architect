import SwiftUI

/// Developer storage on this Mac, opened from the sidebar's footer: a dashboard of the volume, then one section per kind
/// of storage (caches, build folders, versions, Claude, other, app caches, Docker).
struct StorageView: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var folders = Preferences.shared[.storageScanFolders]
    /// Build folders not changed for this many days; 0 shows all.
    @State private var idleDays = 0
    @State private var cleaning = false
    @State private var confirmingDocker = false
    @State private var dockerError: String?

    private static let explanations: [String: String] = [
        StorageSection.caches: "Downloads and caches of developer tools. They come back when needed.",
        StorageSection.build: "Build output and packages in repositories that are not projects here.",
        StorageSection.versions: "Runtimes and toolchains you installed. Removing one means installing it again.",
        StorageSection.claude: "Transcripts and worktrees of folders outside your projects.",
        StorageSection.other: "Large folders in ~/.cache that Architect does not know.",
        StorageSection.apps: "Large caches of other apps in ~/Library/Caches.",
    ]

    private func docker(_ p: Project) -> [DiskItem] {
        (disk.reports[p.id]?.items ?? []).filter { [.image, .volume, .container].contains($0.kind) }
    }

    private func rows(_ section: String) -> [DiskItem] {
        let all = disk.machine.filter { $0.section == section }
        guard section == StorageSection.build, idleDays > 0 else { return all }
        return all.filter { $0.changed.map { Date().timeIntervalSince($0) > Double(idleDays) * 86_400 } ?? true }
    }

    var body: some View {
        let roots = store.projects.map(\.path)
        VStack(spacing: 0) {
            header
            Text("Folders go to the Trash. Space is free once the Trash is emptied.")
                .font(.ui(.caption)).foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.xxl).padding(.bottom, Space.s)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        StorageDashboard { name in withAnimation(Motion.slow) { proxy.scrollTo(name, anchor: .top) } }
                        ForEach(StorageSection.order, id: \.self) { name in
                            StorageSectionView(name, Self.explanations[name] ?? "", items: rows(name), roots: roots,
                                               controls: name == StorageSection.build ? AnyView(buildControls) : nil).id(name)
                        }
                        dockerSection(roots).id(StorageDashboard.docker)
                    }
                    .padding(.bottom, Space.xxl)
                }
            }
        }
        .frame(width: 980, height: 720)
        .background(Theme.bg)
        .sheet(isPresented: $cleaning) { StorageCleanView(items: disk.cleanable, roots: roots).environmentObject(disk) }
        .confirmationDialog("Remove unused Docker data?", isPresented: $confirmingDocker) {
            Button("Remove unused", role: .destructive) { Task { dockerError = await disk.removeUnusedDocker(projects: store.projects) } }
        } message: { Text("Removes stopped containers, dangling images and the build cache. Volumes and tagged images stay.") }
        .alert("Could not remove unused Docker data", isPresented: Binding(get: { dockerError != nil }, set: { if !$0 { dockerError = nil } })) {
            Button("OK") {}
        } message: { Text(dockerError ?? "") }
        .onAppear {
            disk.scanMachine(projects: store.projects, force: disk.machineScanned.map { Date().timeIntervalSince($0) > 3600 } ?? true)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.l) {
            Text("Storage").font(.ui(.title, .semibold)).foregroundStyle(Theme.primary)
            Spacer()
            if let note = disk.dockerNote { Text(note).font(.ui(.body)).foregroundStyle(Theme.accent) }
            if disk.machineScanning || disk.scanning { ProgressView().controlSize(.small) }
            if let d = disk.machineScanned {
                Text("Scanned \(d.formatted(.relative(presentation: .named)))").font(.ui(.body)).foregroundStyle(Theme.secondary)
            }
            Button("Rescan") { rescan() }.disabled(disk.machineScanning && disk.scanning)
            Button("Clean all…") { cleaning = true }.disabled(disk.cleanable.isEmpty)
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, Space.xxl).padding(.vertical, Space.xl)
    }

    private func rescan() {
        disk.scanMachine(projects: store.projects, force: true)
        disk.scan(projects: store.projects)
    }

    // MARK: build folders

    private var buildControls: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if folders.isEmpty {
                HStack(spacing: Space.l) {
                    Button("Choose folders to search…") { choose() }
                    Text("Architect looks for node_modules, target and other build folders in the folders you choose.")
                        .font(.ui(.caption)).foregroundStyle(Theme.secondary)
                }
            } else {
                HStack(spacing: Space.s) {
                    ForEach(folders, id: \.self) { f in
                        HStack(spacing: Space.xs) {
                            Text((f as NSString).abbreviatingWithTildeInPath).font(.mono(.caption)).lineLimit(1).truncationMode(.middle)
                            Button { setFolders(folders.filter { $0 != f }) } label: { Image(systemName: "xmark").font(.ui(.glyph)) }
                                .buttonStyle(.plain).help("Stop searching this folder").accessibilityLabel("Remove \(f)")
                        }
                        .foregroundStyle(Theme.primary).padding(.horizontal, Space.m).frame(height: Height.small)
                        .background(Theme.selected, in: RoundedRectangle(cornerRadius: Radius.s))
                    }
                    Button("Add…") { choose() }
                    Spacer()
                    Picker("Not changed in", selection: $idleDays) {
                        Text("any time").tag(0); Text("30 days").tag(30); Text("90 days").tag(90); Text("a year").tag(365)
                    }
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, Space.xxl).padding(.bottom, Space.s)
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

    // MARK: Docker

    private func dockerSection(_ roots: [String]) -> some View {
        let claimed = store.projects.map { (project: $0, items: docker($0)) }.filter { !$0.items.isEmpty }
        let groups: [(title: String?, items: [DiskItem])] = [("Not claimed by any project", disk.unclaimed)] + claimed.map { ($0.project.name, $0.items) }
        return StorageSectionView(StorageDashboard.docker, "Images, containers, volumes and build cache.", groups: groups, roots: roots,
                                  accessory: AnyView(Button("Remove unused…") { confirmingDocker = true }.disabled(disk.scanning)))
    }
}
