import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var terminals: Terminals
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var browser: BrowserModel
    @State private var showingDocker = false
    @Binding var selection: Project.ID?
    @Binding var tab: ProjectTab
    let addProject: () -> Void
    @State private var removing: Project?
    @State private var renaming: Project?
    @State private var configuring: Project?
    @State private var newName = ""
    @State private var hovered: Project.ID?
    @AppStorage("sidebar") private var shown = true
    /// Ids of the projects whose terminals are folded away, comma separated.
    @AppStorage("collapsedProjects") private var collapsed = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Spacer()
                IconButton("sidebar.left", "Hide sidebar (⌘B)") { shown = false }
                IconButton("plus", "Add project folder", action: addProject)
            }
            .padding(.horizontal, 8).frame(height: Theme.barHeight).padding(.bottom, 4)
            .background(WindowDragArea())
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(store.projects) { section($0) }
                }
                .padding(.leading, 8).padding(.trailing, 2).padding(.vertical, 4)
            }
            if !disk.unclaimed.isEmpty {
                Button { showingDocker = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "shippingbox").font(.system(size: 11))
                        Text("Unclaimed Docker data")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: disk.unclaimedTotal, countStyle: .file))
                    }
                    .font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                    .padding(.horizontal, 8).frame(height: 28)
                    .hoverRow()
                }
                .buttonStyle(.plain).help("Show all Docker data on this machine")
                .padding(.leading, 8).padding(.trailing, 2).padding(.vertical, 8)
                .sheet(isPresented: $showingDocker) { DockerDataView().environmentObject(disk).environmentObject(store) }
            }
        }
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { project in
            Button("Remove", role: .destructive) { remove(project) }
        } message: { project in
            Text(project.removalWarning(terminals: terminals.sessions(of: project.id).count))
        }
        .alert("Rename project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { project in
            TextField("Name", text: $newName)
            Button("Rename") { store.renameProject(project.id, to: newName) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Only the name in Architect changes, not the folder.") }
        .sheet(item: $configuring) { ProjectSettingsView(project: $0).environmentObject(store) }
    }

    private func remove(_ project: Project) {
        if selection == project.id { selection = nil }
        terminals.killAll(in: project.id)
        browser.closeAll(in: project.id)
        store.removeProject(project.id)
    }

    private func toggle(_ id: Project.ID) {
        var ids = Set(collapsed.split(separator: ",").map(String.init))
        if ids.remove(id.uuidString) == nil { ids.insert(id.uuidString) }
        collapsed = ids.sorted().joined(separator: ",")
    }

    private func newTerminal(_ project: Project) {
        selection = project.id
        tab = .sessions
        if collapsed.contains(project.id.uuidString) { toggle(project.id) }
        terminals.newTerminal(in: project.id)
    }

    private func section(_ project: Project) -> some View {
        let sessions = terminals.sessions(of: project.id)
        let ended = terminals.resumable(project)
        let folded = collapsed.contains(project.id.uuidString)
        let current = selection == project.id
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button { toggle(project.id) } label: {
                    Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.secondary).frame(width: 16, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain).opacity(sessions.isEmpty && ended.isEmpty ? 0 : 1).disabled(sessions.isEmpty && ended.isEmpty)
                .accessibilityLabel(folded ? "Show terminals" : "Hide terminals")
                Button { selection = project.id } label: {
                    HStack(spacing: 6) {
                        Text(project.name).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(current ? Theme.primary : Theme.secondary).lineLimit(1)
                        if folded, !sessions.isEmpty {
                            Text("\(sessions.count)").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                            // Folded away, the terminals still say when one of them works or wants the owner.
                            let status = terminals.status(of: project.id)
                            if status != .idle { StatusDot(status: status) }
                        }
                        Spacer(minLength: 0)
                        if hovered != project.id, let r = disk.reports[project.id] {
                            Text(ByteCountFormatter.string(fromByteCount: r.total, countStyle: .file))
                                .font(.system(size: 11)).foregroundStyle(Theme.secondary).fixedSize()
                        }
                        if project.openTaskCount > 0 {
                            Text("\(project.openTaskCount)").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent)
                                .help("\(project.openTaskCount) open tasks")
                        }
                    }
                    .frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if hovered == project.id { IconButton("plus", "New terminal in \(project.name)") { newTerminal(project) } }
            }
            .padding(.leading, 2).padding(.trailing, hovered == project.id ? 2 : 8)
            .hoverRow(selected: current && tab != .sessions, radius: 8)
            .onHover { if $0 { hovered = project.id } else if hovered == project.id { hovered = nil } }
            .contextMenu {
                Button("New Terminal") { newTerminal(project) }
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.activePath)]) }
                Divider()
                Button("Rename…") { newName = project.name; renaming = project }
                Button("Move Up") { store.moveProject(project.id, by: -1) }.disabled(project.id == store.projects.first?.id)
                Button("Move Down") { store.moveProject(project.id, by: 1) }.disabled(project.id == store.projects.last?.id)
                Button("Project Settings…") { configuring = project }
                Divider()
                Button("Remove from Architect…", role: .destructive) { removing = project }
            }
            if !folded {
                ForEach(sessions) { row($0, project) }
                ForEach(ended) { c in
                    ResumeRow(session: c, project: project) { selection = project.id; tab = .sessions }
                }
            }
        }
    }

    private func row(_ s: SessionInfo, _ project: Project) -> some View {
        let selected = selection == project.id && tab == .sessions && terminals.focusedPane(project.id) == s.id
        let name = terminals.name(s)
        let status = terminals.status(s)
        return Button {
            selection = project.id
            tab = .sessions
            terminals.show(s.id, in: project.id)
        } label: {
            HStack(spacing: 8) {
                PromptTile(title: s.title)
                Text(name).font(.system(size: 12.5, weight: status == .waiting ? .semibold : .regular))
                    .foregroundStyle(selected || status == .waiting ? Theme.primary : Theme.terminalText).lineLimit(1).layoutPriority(1)
                if name == s.title {  // a named Claude session does not need its folder
                    Text(s.cwd.abbreviatingHome).font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                StatusDot(status: status)
            }
            .padding(.leading, 10).padding(.trailing, 8).frame(height: 30)
            .hoverRow(selected: selected, radius: 8)
        }
        .buttonStyle(.plain)
        .help(name + "\n" + s.cwd.abbreviatingHome + "\n" + status.label)
        .contextMenu {
            Button("Open to the Side") {
                selection = project.id
                tab = .sessions
                terminals.show(s.id, in: project.id, split: true)
            }
            Button("Kill Terminal", role: .destructive) { terminals.kill(s.id) }
        }
    }
}
