import SwiftUI

/// The Code tab: file tree on the left, open-file tabs and Monaco on the right, quick open on top.
struct CodeView: View {
    @EnvironmentObject private var code: CodeModel
    let project: Project

    @AppStorage("codeTree") private var tree = true
    private var root: String { project.activePath }

    var body: some View {
        let state = code.state(root)
        HSplitView {
            if tree {
                Group {
                    if code.searching { CodeSearchView(search: code.search, root: root) } else { FileTreeView(root: root) }
                }
                .frame(minWidth: 220, idealWidth: 250, maxWidth: 480).padding(.trailing, 3)
            }
            VStack(spacing: 0) {
                CodeTabsView(root: root, tree: $tree)
                if let a = state.active, let disk = code.conflicts[a] { CodeConflictBar(path: a, disk: disk) }
                if let a = state.active, code.diffing == a || (code.marks[root]?.files[relativePath(a, in: root)] == .modified && code.files[a] != nil) {
                    CodeGitBar(path: a, root: root)
                }
                ZStack {
                    CodeEditor(web: code.editor, palette: Theme.palette)
                    if let a = state.active, case .text? = code.files[a] {} else { notice(state.active) }
                }
                if let a = state.active {
                    CodeStatusBar(web: code.editor, changed: (code.marks[root] ?? Marks()).files.count, unsaved: code.dirty.contains(a))
                }
            }
            .panel()
            .frame(minWidth: 300, maxWidth: .infinity)
            .padding(.leading, tree ? 3 : 0)
            .layoutPriority(1)
        }
        .background { shortcuts }
        .overlay {
            if code.gotoLine {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { code.gotoLine = false }
                    GoToLineView().padding(.top, 48)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .overlay {
            if code.quickOpen {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { code.quickOpen = false }
                    QuickOpenView(root: root).padding(.top, 48)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .task(id: root) {
            code.appear(root)
            while !Task.isCancelled {
                await pollPause(3)
                if !Task.isCancelled { await code.refresh(root) }
            }
        }
        .onDisappear { code.quickOpen = false; code.gotoLine = false }
        .alert("Could not save the file", isPresented: Binding(get: { code.problem != nil }, set: { if !$0 { code.problem = nil } })) {
            Button("OK") {}
        } message: { Text(code.problem ?? "") }
    }

    /// Keys for when the focus is not in the editor (inside it, the page passes them on). ponytail: these belong in the
    /// app's menu; see the report.
    private var shortcuts: some View {
        Group {
            Button("Search in Files") { code.showSearch() }.keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Go to Line") { if state(root).active != nil { code.gotoLine = true } }.keyboardShortcut("g", modifiers: .control)
        }
        .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false)
    }

    private func state(_ root: String) -> CodeModel.State { code.state(root) }

    @ViewBuilder private func notice(_ active: String?) -> some View {
        let text: String = switch active.flatMap({ code.files[$0] }) {
        case nil: active == nil ? "No file open" : ""
        case .tooLarge?: "Too large to show"
        case .binary?: "Binary file"
        default: "Cannot read this file"
        }
        VStack(spacing: 12) {
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            if active == nil {
                HStack(spacing: 8) {
                    Button("Go to file  ⌘P") { code.quickOpen = true }
                    Button("New file  ⌘N") { code.newUntitled(in: root) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg)
    }
}

/// Path relative to the project folder.
func relativePath(_ path: String, in root: String) -> String {
    path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
}
