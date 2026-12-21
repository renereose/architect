import SwiftUI

/// Developer storage on this Mac, opened from the sidebar's footer: a rail of views (overview, projects, worktrees, caches…)
/// on the left, the chosen view on the right.
struct StorageView: View {
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var selected = StorageViewKind.overview
    @State private var cleaning = false

    private func text(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    var body: some View {
        HStack(spacing: 0) {
            rail
            Rectangle().fill(Theme.line).frame(width: 1)
            VStack(spacing: 0) {
                header
                ScrollView { content.padding(.horizontal, Space.xxl).padding(.bottom, Space.xxl).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
        .frame(width: 1100, height: 760)
        .background(Theme.bg)
        .sheet(isPresented: $cleaning) { StorageCleanView(items: disk.cleanable, roots: store.projects.map(\.path)).environmentObject(disk) }
        .onAppear {
            disk.scanMachine(projects: store.projects, force: disk.machineScanned.map { Date().timeIntervalSince($0) > 3600 } ?? true)
            if store.projects.contains(where: { disk.reports[$0.id] == nil }) { disk.scan(projects: store.projects) }
        }
    }

    @ViewBuilder private var content: some View {
        switch selected {
        case .overview: StorageOverview { selected = $0 }
        case .projects: StorageProjectsView()
        case .worktrees: StorageWorktreesView()
        case .build: StorageBuildView()
        case .docker: StorageDockerView()
        default: StorageSectionPane(kind: selected)
        }
    }

    // MARK: rail

    private var rail: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text("Storage").font(.ui(.title, .semibold)).foregroundStyle(Theme.primary).padding(.horizontal, Space.m).padding(.bottom, Space.l)
            ForEach(StorageViewKind.allCases) { kind in
                Button { selected = kind } label: {
                    HStack(spacing: Space.m) {
                        Image(systemName: kind.icon).frame(width: 18).foregroundStyle(selected == kind ? Theme.accent : Theme.secondary)
                        Text(kind.rawValue).font(.ui(.body)).foregroundStyle(Theme.primary).lineLimit(1)
                        Spacer(minLength: Space.xs)
                        if kind != .overview { Text(text(kind.summary(disk, store.projects).bytes)).font(.mono(.caption)).foregroundStyle(Theme.secondary) }
                    }
                    .padding(.horizontal, Space.m).frame(height: Height.control).contentShape(Rectangle())
                }
                .buttonStyle(RowStyle(selected: selected == kind)).accessibilityLabel(kind.rawValue)
            }
            Spacer()
            let volume = max(StorageScan.totalBytes(), 1)
            VStack(alignment: .leading, spacing: Space.s) {
                Text("\(text(disk.free)) free of \(text(volume))").font(.ui(.caption, .medium)).foregroundStyle(Theme.primary)
                Rectangle().fill(Theme.line).frame(height: 6).overlay(alignment: .leading) {
                    GeometryReader { geo in
                        Rectangle().fill(Theme.accent).frame(width: geo.size.width * CGFloat(max(volume - disk.free, 0)) / CGFloat(volume))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3)).accessibilityHidden(true)
                Text("Folders go to the Trash. Space is free once the Trash is emptied.").font(.ui(.caption)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Space.m)
        }
        .padding(Space.l)
        .frame(width: 210).frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.window)
    }

    // MARK: header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.l) {
            Text(selected.rawValue).font(.ui(.title, .semibold)).foregroundStyle(Theme.primary)
            if selected != .overview {
                Text(text(selected.summary(disk, store.projects).bytes)).font(.mono(.body)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            if disk.machineScanning || disk.scanning { ProgressView().controlSize(.small) }
            if let d = disk.machineScanned {
                Text("Scanned \(d.formatted(.relative(presentation: .named)))").font(.ui(.body)).foregroundStyle(Theme.secondary)
            }
            Button("Rescan") { rescan() }.disabled(disk.machineScanning && disk.scanning)
            Button("Clean all…") { cleaning = true }.disabled(disk.cleanable.isEmpty).help("Caches and old build folders that are safe to remove")
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, Space.xxl).padding(.vertical, Space.xl)
    }

    private func rescan() {
        disk.scanMachine(projects: store.projects, force: true)
        disk.scan(projects: store.projects)
    }
}
