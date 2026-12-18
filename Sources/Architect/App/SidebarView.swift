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
    @State private var newName = ""
    @State private var hovered: Project.ID?
    @AppStorage("sidebar") private var shown = true
    /// Ids of the projects whose terminals are folded away, comma separated.
    @AppStorage("collapsedProjects") private var collapsed = ""
    @State private var renamingTerminal: String?
    /// What is being dragged to a new place in the list, "p:" and a project id or "t:" and a terminal id, and the row
    /// it is over.
    @State private var dragged: String?
    @State private var over: String?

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
        .renameTerminal($renamingTerminal)
    }

    /// A row that can be dragged to another place among its kind (`key` is "p:…" or "t:…"), and dropped on.
    private func reorderable(_ view: some View, _ key: String, move: @escaping (String) -> Void) -> some View {
        view
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent, lineWidth: 1.5).opacity(over == key ? 1 : 0).allowsHitTesting(false))
            .onDrag {
                dragged = key
                return NSItemProvider(object: key as NSString)
            }
            .onDrop(of: [.plainText], delegate: Reorder(key: key, dragged: $dragged, over: $over, move: move))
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
        let folded = collapsed.contains(project.id.uuidString)
        let current = selection == project.id
        return VStack(alignment: .leading, spacing: 2) {
            reorderable(HStack(spacing: 4) {
                Button { toggle(project.id) } label: {
                    Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.secondary).frame(width: 16, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain).opacity(sessions.isEmpty ? 0 : 1).disabled(sessions.isEmpty)
                .accessibilityLabel(folded ? "Show terminals" : "Hide terminals")
                HStack(spacing: 6) {
                    Text(project.name).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(current ? Theme.primary : Theme.secondary).lineLimit(1)
                    if folded { Text("\(sessions.count)").font(.system(size: 11)).foregroundStyle(Theme.secondary).opacity(sessions.isEmpty ? 0 : 1) }
                    if folded, let r = terminals.rollUp(project.id) { WorkStatusMark(mark: r.mark, count: r.needsInput) }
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
                .onTapGesture { selection = project.id }  // not a Button: a button would not let the row be dragged
                .accessibilityAddTraits(.isButton)
                if hovered == project.id { IconButton("plus", "New terminal in \(project.name)") { newTerminal(project) } }
            }
            .padding(.leading, 2).padding(.trailing, hovered == project.id ? 2 : 8)
            .hoverRow(selected: current && tab != .sessions, radius: 8), "p:" + project.id.uuidString) { from in
                if let id = UUID(uuidString: from) { store.projects = store.projects.moving(id, to: project.id) }
            }
            .onHover { if $0 { hovered = project.id } else if hovered == project.id { hovered = nil } }
            .contextMenu {
                Button("New Terminal") { newTerminal(project) }
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.activePath)]) }
                Divider()
                Button("Rename…") { newName = project.name; renaming = project }
                Button("Move Up") { store.moveProject(project.id, by: -1) }.disabled(project.id == store.projects.first?.id)
                Button("Move Down") { store.moveProject(project.id, by: 1) }.disabled(project.id == store.projects.last?.id)
                Divider()
                Button("Remove from Architect…", role: .destructive) { removing = project }
            }
            if !folded { ForEach(sessions) { row($0, project) } }
        }
    }

    private func row(_ s: SessionInfo, _ project: Project) -> some View {
        let selected = selection == project.id && tab == .sessions && terminals.focusedPane(project.id) == s.id
        let name = terminals.name(s)
        let mark = terminals.mark(s.id)
        let folder = terminals.folder(s)
        // Not a Button: a button would not let the row be dragged. A double-click renames; its first click shows it.
        let row = HStack(spacing: 8) {
            PromptTile(title: s.title, mark: mark)
            Text(name).font(.system(size: 12.5)).foregroundStyle(selected ? Theme.primary : Theme.terminalText).lineLimit(1).layoutPriority(1)
            if !terminals.isNamed(s) {  // a named terminal or Claude session does not need its folder
                Text(folder.abbreviatingHome).font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if let mark { WorkStatusMark(mark: mark) }
        }
        .padding(.leading, 10).padding(.trailing, 8).frame(height: 30)
        .hoverRow(selected: selected, radius: 8)
        .onTapGesture {
            selection = project.id
            tab = .sessions
            terminals.show(s.id, in: project.id)
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { renamingTerminal = s.id })
        .accessibilityAddTraits(.isButton)
        return reorderable(row, "t:" + s.id) { from in terminals.moveTerminal(from, to: s.id, in: project.id) }
        .help(name + "\n" + folder.abbreviatingHome + (mark.map { "\n" + $0.help } ?? ""))
        .contextMenu {
            Button("Open to the Side") {
                selection = project.id
                tab = .sessions
                terminals.show(s.id, in: project.id, split: true)
            }
            Button("Rename…") { renamingTerminal = s.id }
            Button("Kill Terminal", role: .destructive) { terminals.end(s.id) }
        }
    }
}

/// Drops in the sidebar's list: a project onto a project, a terminal onto a terminal (of the same project; the
/// move checks that). The dragged row takes the target's place.
private struct Reorder: DropDelegate {
    let key: String
    @Binding var dragged: String?
    @Binding var over: String?
    let move: (String) -> Void

    private var fits: Bool { dragged.map { $0 != key && $0.prefix(2) == key.prefix(2) } ?? false }

    func validateDrop(info: DropInfo) -> Bool { fits }
    func dropEntered(info: DropInfo) { if fits { over = key } }
    func dropExited(info: DropInfo) { if over == key { over = nil } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: fits ? .move : .forbidden) }

    func performDrop(info: DropInfo) -> Bool {
        defer { dragged = nil; over = nil }
        guard fits, let from = dragged, let provider = info.itemProviders(for: [.plainText]).first else { return false }
        // The dropped text must be the dragged row's key: a drag that was given up leaves `dragged` behind.
        let move = move
        _ = provider.loadObject(ofClass: NSString.self) { text, _ in
            guard text as? String == from else { return }
            DispatchQueue.main.async { move(String(from.dropFirst(2))) }
        }
        return true
    }
}
