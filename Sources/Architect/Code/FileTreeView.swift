import SwiftUI

struct FileTreeView: View {
    @EnvironmentObject private var code: CodeModel
    let root: String
    @FocusState private var focused: Bool

    private struct Row: Identifiable {
        let entry: DirEntry
        let depth: Int
        var id: String { entry.path }
    }

    private func rows(_ dir: String, depth: Int, expanded: Set<String>) -> [Row] {
        (code.listings[dir] ?? []).flatMap { e -> [Row] in
            [Row(entry: e, depth: depth)] + (e.isDir && expanded.contains(e.path) ? rows(e.path, depth: depth + 1, expanded: expanded) : [])
        }
    }

    var body: some View {
        let state = code.state(root)
        let marks = code.marks[root] ?? Marks()
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text((root as NSString).lastPathComponent).font(.ui(.body, .semibold))
                    .foregroundStyle(Theme.primary).lineLimit(1).help(root.abbreviatingHome)
                Spacer(minLength: 4)
                IconButton("doc.badge.plus", "New file…") { code.askNew(in: root) }
                IconButton("folder.badge.plus", "New folder") { code.askNew(folder: true, in: root) }
                IconButton("arrow.down.right.and.arrow.up.left", "Collapse all folders") { code.collapseAll(root) }
                    .disabled(state.expanded.isEmpty)
            }
            .padding(.leading, Space.l).padding(.trailing, Space.s).frame(height: Height.bar)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows(root, depth: 0, expanded: state.expanded)) { row($0, state, marks) }
                    }
                    .padding(.horizontal, Space.s).padding(.bottom, Space.s)
                }
                .onChange(of: state.active) { _, path in if let path { proxy.scrollTo(path) } }
                .onChange(of: state.selected) { _, path in if let path { proxy.scrollTo(path) } }
                .focusable().focused($focused).focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in  // the selection moves; Space opens it
                    let list = rows(root, depth: 0, expanded: state.expanded)
                    guard !list.isEmpty else { return .ignored }
                    let at = list.firstIndex { $0.id == state.selected }
                    let next = at.map { min(max($0 + (press.key == .downArrow ? 1 : -1), 0), list.count - 1) } ?? 0
                    code.select(list[next].id, in: root)
                    return .handled
                }
                .onKeyPress(.space) {
                    guard let path = state.selected, let row = rows(root, depth: 0, expanded: state.expanded).first(where: { $0.id == path }) else { return .ignored }
                    code.pick(row.entry, in: root)
                    return .handled
                }
                .onKeyPress(.return) {
                    guard let path = state.selected else { return .ignored }
                    code.askRename(path, in: root)
                    return .handled
                }
                .onKeyPress(keys: [.delete, "\u{7F}"]) { press in
                    guard press.modifiers.contains(.command), let path = state.selected else { return .ignored }
                    code.askTrash(path, in: root)
                    return .handled
                }
            }
        }
        .panel()
    }

    private func row(_ row: Row, _ state: CodeModel.State, _ marks: Marks) -> some View {
        let e = row.entry
        let rel = relativePath(e.path, in: root)
        let mark = e.isDir ? nil : marks.files[rel]
        let tint: Color? = e.isDir ? (marks.dirs.contains(rel) ? Theme.accent : nil) : mark?.color
        let open = state.expanded.contains(e.path)
        return HStack(spacing: 0) {
            ForEach(0..<row.depth, id: \.self) { _ in
                Rectangle().fill(Theme.line).frame(width: 1).frame(width: 14)
            }
            Image(systemName: open ? "chevron.down" : "chevron.right")
                .font(.ui(.tiny, .semibold)).frame(width: 14).foregroundStyle(Theme.secondary).opacity(e.isDir ? 1 : 0)
            FileIcon(name: e.name, folder: e.isDir, open: open).padding(.trailing, Space.s)
            Text(e.name).font(.ui(.body)).foregroundStyle(tint ?? Theme.terminalText).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if let mark { Text(mark.letter).font(.mono(.caption, .medium)).foregroundStyle(mark.color) }
        }
        .padding(.leading, Space.xxs).padding(.trailing, Space.m).frame(height: Height.small)
        .hoverRow(selected: e.path == state.selected, radius: Radius.s)
        .onTapGesture { code.pick(e, in: root); focused = true }
        .simultaneousGesture(TapGesture(count: 2).onEnded { if !e.isDir { code.keep(e.path, in: root) } })
        .contextMenu {
            Button("New File…") { code.askNew(in: root, at: e.path) }
            Button("New Folder…") { code.askNew(folder: true, in: root, at: e.path) }
            Divider()
            FileMenu(code: code, path: e.path, root: root)
        }
        .help(rel)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityAction { code.pick(e, in: root) }
    }
}

/// What the context menus of a file in the tree and of its tab have in common.
struct FileMenu: View {
    let code: CodeModel
    let path: String
    let root: String

    var body: some View {
        if Far.at(path) == nil {
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            Button("Open in Default App") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            Divider()
        }
        Button("Copy Path") { copy(FarPath.native(path)) }
        Button("Copy Relative Path") { copy(relativePath(path, in: root)) }
        Divider()
        Button("Rename…") { code.askRename(path, in: root) }
        Button("Move to Trash…", role: .destructive) { code.askTrash(path, in: root) }
    }

    private func copy(_ s: String) { Toast.shared.copy(s, "Path copied") }
}
