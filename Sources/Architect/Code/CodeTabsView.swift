import SwiftUI

/// The strip over the editor: the tree button and the open files' tabs, and under them the active file's path.
struct CodeTabsView: View {
    @EnvironmentObject private var code: CodeModel
    let root: String
    @Binding var tree: Bool
    @State private var hovered: String?

    var body: some View {
        let state = code.state(root)
        let marks = code.marks[root] ?? Marks()
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                IconButton("list.bullet.indent", tree ? "Hide files" : "Show files") { tree.toggle() }.padding(.leading, 6)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 2) { ForEach(state.open, id: \.self) { tab($0, state, marks) } }.padding(.trailing, 6)
                    }
                    .onChange(of: state.active) { _, path in if let path { proxy.scrollTo(path) } }
                }
            }
            .frame(height: 34).background(Theme.window)
            Rectangle().fill(Theme.line).frame(height: 1)
            if let a = state.active {
                breadcrumb(a)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 24)
                    .contextMenu { FileMenu(code: code, path: a, root: root) }
            }
        }
    }

    /// The file's path, each part a button that shows that folder (or the file) in the tree.
    private func breadcrumb(_ file: String) -> some View {
        let parts = relativePath(file, in: root).split(separator: "/").map(String.init)
        return HStack(spacing: 4) {
            ForEach(Array(parts.enumerated()), id: \.offset) { i, name in
                if i > 0 { Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.secondary.opacity(0.6)) }
                let target = root + "/" + parts[...i].joined(separator: "/")
                Button { tree = true; code.revealInTree(target, in: root) } label: {
                    Text(name).font(.system(size: 11)).lineLimit(1)
                        .foregroundStyle(i == parts.count - 1 ? Theme.primary : Theme.secondary)
                        .padding(.horizontal, 3).frame(height: 18).hoverRow(radius: 4)
                }
                .buttonStyle(.plain).help("Show in the file tree")
                .layoutPriority(i == parts.count - 1 ? 1 : 0)
            }
        }
    }

    private func tab(_ path: String, _ state: CodeModel.State, _ marks: Marks) -> some View {
        let active = path == state.active
        let name = (path as NSString).lastPathComponent
        let unsaved = code.dirty.contains(path)
        return HStack(spacing: 4) {
            FileIcon(name: name)
            Text(name).font(.system(size: 12)).italic(state.preview == path)
                .foregroundStyle(marks.files[relativePath(path, in: root)]?.color ?? (active ? Theme.primary : Theme.secondary))
                .lineLimit(1).fixedSize()
            Button { code.close(path, in: root) } label: {
                // A dot marks unsaved edits; it turns into the close button under the pointer.
                Image(systemName: unsaved && hovered != path ? "circle.fill" : "xmark").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(unsaved ? Theme.accent : Theme.secondary)
                    .frame(width: 16, height: 16).hoverRow(radius: 4)
            }
            .buttonStyle(.plain).opacity(active || unsaved || hovered == path ? 1 : 0)
            .accessibilityLabel("Close \(name)" + (unsaved ? ", unsaved" : ""))
        }
        .padding(.leading, 8).padding(.trailing, 5).frame(height: 26)
        .hoverRow(selected: active)
        .onHover { if $0 { hovered = path } else if hovered == path { hovered = nil } }
        .onTapGesture { code.activate(path, in: root) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { code.keep(path, in: root) })
        .draggable(path)
        .dropDestination(for: String.self) { items, _ in
            guard let from = items.first, state.open.contains(from) else { return false }
            code.moveTab(from, onto: path, in: root)
            return true
        }
        .contextMenu {
            Button("Close") { code.close(path, in: root) }
            Button("Close Others") { for p in state.open where p != path { code.close(p, in: root) } }
            Button("Close All") { for p in state.open { code.close(p, in: root) } }
            Divider()
            FileMenu(code: code, path: path, root: root)
        }
        .help(relativePath(path, in: root))
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}
