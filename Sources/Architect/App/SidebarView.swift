import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var terminals: Terminals
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var browser: BrowserModel
    @State private var showingStorage = false
    @Binding var selection: Project.ID?
    @Binding var tab: ProjectTab
    let addProject: () -> Void
    @State private var removing: Project?
    @State private var renaming: Project?
    @State private var configuring: Project?
    @State private var continuing: Continuing?
    private struct Continuing: Identifiable { let project: Project, computer: RemoteComputer; var id: UUID { project.id } }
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
                    ForEach(store.projects) { section($0) }
                    ForEach(Remote.shared.computers) { RemoteSection(computer: $0) }
                }
                .padding(.leading, Space.m).padding(.trailing, Space.xxs).padding(.vertical, Space.xs)
            }
            storageRow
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
        .sheet(item: $continuing) { ContinueView(project: $0.project, computer: $0.computer) }
        .alert("The project is on \(Remote.shared.continued?.computer ?? "") now", isPresented: Binding(get: { Remote.shared.continued != nil }, set: { if !$0 { Remote.shared.continued = nil } }),
               presenting: Remote.shared.continued.flatMap { c in store.projects.first { $0.id == c.project } }) { project in
            Button("Remove from This Mac's List", role: .destructive) { remove(project) }
            Button("Keep It Here Too", role: .cancel) {}
        } message: { project in
            Text("The tasks of the two are separate from now on, so one of them soon falls behind. " + project.removalWarning(terminals: terminals.sessions(of: project.id).count))
        }
        .sheet(item: $configuring) { ProjectSettingsView(project: $0).environmentObject(store) }
    }

    /// A row that can be dragged to another place among its kind (`key` is "p:…" or "t:…"), and dropped on.
    private func reorderable(_ view: some View, _ key: String, move: @escaping (String) -> Void) -> some View {
        view
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Theme.accent, lineWidth: 1.5).opacity(over == key ? 1 : 0).allowsHitTesting(false))
            .onDrag {
                dragged = key
                terminals.dragging = key.hasPrefix("t:") ? String(key.dropFirst(2)) : nil  // a terminal's row drops on a pane's side too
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
        let ended = terminals.resumable(project)
        let folded = collapsed.contains(project.id.uuidString)
        let current = selection == project.id
        return VStack(alignment: .leading, spacing: Space.xxs) {
            reorderable(HStack(spacing: Space.xs) {
                Button { toggle(project.id) } label: {
                    Image(systemName: folded ? "chevron.right" : "chevron.down").font(.ui(.tiny, .semibold))
                        .foregroundStyle(Theme.secondary).frame(width: 16, height: Height.control).contentShape(Rectangle())
                }
                .buttonStyle(IconStyle()).opacity(sessions.isEmpty && ended.isEmpty ? 0 : 1).disabled(sessions.isEmpty && ended.isEmpty)
                .accessibilityLabel(folded ? "Show terminals" : "Hide terminals")
                HStack(spacing: Space.s) {
                    Text(project.name).font(.ui(.body, .semibold))
                        .foregroundStyle(current ? Theme.primary : Theme.secondary).lineLimit(1)
                    if folded { Text("\(sessions.count)").font(.ui(.caption)).foregroundStyle(Theme.secondary).opacity(sessions.isEmpty ? 0 : 1) }
                    if folded, let r = terminals.rollUp(project.id) { WorkStatusMark(mark: r.mark, count: r.needsInput) }
                    Spacer(minLength: 0)
                    if hovered != project.id, let r = disk.reports[project.id] {
                        let size = ByteCountFormatter.string(fromByteCount: r.total, countStyle: .file)
                        Text(size).font(.ui(.tiny).monospacedDigit()).foregroundStyle(Theme.secondary.opacity(0.7)).fixedSize()
                            .help("\(size) on disk; the Disk tab shows what takes it").accessibilityLabel("\(size) on disk")
                    }
                    if project.openTaskCount > 0 {
                        Text("\(project.openTaskCount)").font(.ui(.caption, .semibold)).foregroundStyle(Theme.accent)
                            .help("\(project.openTaskCount) open tasks")
                    }
                }
                .frame(height: Height.control).contentShape(Rectangle())
                .keyRow { selection = project.id }  // not a Button: a button would not let the row be dragged
                if hovered == project.id { IconButton("plus", "New terminal in \(project.name)") { newTerminal(project) }.transition(.opacity) }
            }
            .padding(.leading, Space.xxs).padding(.trailing, hovered == project.id ? 2 : 8)
            .hoverRow(selected: current && tab != .sessions, radius: Radius.m), "p:" + project.id.uuidString) { from in
                if let id = UUID(uuidString: from) { store.projects = store.projects.moving(id, to: project.id) }
            }
            .onHover { on in withAnimation(Motion.fast) { if on { hovered = project.id } else if hovered == project.id { hovered = nil } } }
            .contextMenu {
                Button("New Terminal") { newTerminal(project) }
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.activePath)]) }
                Divider()
                Button("Rename…") { newName = project.name; renaming = project }
                Button("Move Up") { store.moveProject(project.id, by: -1) }.disabled(project.id == store.projects.first?.id)
                Button("Move Down") { store.moveProject(project.id, by: 1) }.disabled(project.id == store.projects.last?.id)
                Button("Project Settings…") { configuring = project }
                ForEach(Remote.shared.computers.filter { $0.state == .online }) { c in
                    Button("Continue on \(c.name)…") { continuing = Continuing(project: project, computer: c) }
                }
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
        let mark = terminals.mark(s.id)
        let folder = terminals.folder(s)
        // Not a Button: a button would not let the row be dragged. A double-click renames; its first click shows it.
        let row = HStack(spacing: Space.m) {
            PromptTile(title: s.title, mark: mark)
            Text(name).font(.ui(.body, mark == .needsInput ? .semibold : .regular)).foregroundStyle(selected ? Theme.primary : Theme.terminalText).lineLimit(1).layoutPriority(1)
            if !terminals.isNamed(s) {  // a named terminal or Claude session does not need its folder
                Text(folder.abbreviatingHome).font(.ui(.caption)).foregroundStyle(Theme.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if let mark { WorkStatusMark(mark: mark) }
        }
        .padding(.leading, Space.m).padding(.trailing, Space.m).frame(height: Height.control)
        .hoverRow(selected: selected, radius: Radius.m)
        .keyRow {
            selection = project.id
            tab = .sessions
            terminals.show(s.id, in: project.id)
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { renamingTerminal = s.id })
        return reorderable(row, "t:" + s.id) { from in terminals.moveTerminal(from, to: s.id, in: project.id) }
        .help(name + "\n" + folder.abbreviatingHome + (mark.map { "\n" + $0.help } ?? ""))
        .contextMenu {
            Menu("Open Beside the Focused Pane") {
                ForEach([("On the Right", Terminals.Place.right), ("On the Left", .left), ("Above", .above), ("Below", .below)], id: \.0) { title, place in
                    Button(title) {
                        selection = project.id
                        tab = .sessions
                        terminals.show(s.id, in: project.id, split: place)
                    }
                }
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
