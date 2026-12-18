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
                VStack(spacing: 0) {
                    CodeSideSwitch(changes: code.changes, count: (code.marks[root] ?? Marks()).files.count)
                    Group {
                        if code.changes.open { CodeChangesView(changes: code.changes, root: root) }
                        else if code.searching { CodeSearchView(search: code.search, root: root) }
                        else { FileTreeView(root: root) }
                    }
                }
                .frame(minWidth: 220, idealWidth: 250, maxWidth: 480).padding(.trailing, Space.xxs)
            }
            VStack(spacing: 0) {
                CodeTabsView(root: root, tree: $tree)
                if let a = state.active, let disk = code.conflicts[a] { CodeConflictBar(path: a, disk: disk) }
                if let c = code.changes.shown {
                    CodeChangesBar(changes: code.changes, change: c)
                } else if let a = state.active, code.diffing == a || (code.marks[root]?.files[relativePath(a, in: root)] == .modified && code.files[a] != nil) {
                    CodeGitBar(path: a, root: root)
                }
                ZStack {
                    CodeEditor(web: code.editor, palette: Theme.palette)
                    if code.changes.shown != nil {
                        if let n = code.changes.notice { message(n) }
                    } else if let a = state.active, case .text? = code.files[a] {} else { notice(state.active) }
                }
                if let a = state.active, code.changes.shown == nil {
                    CodeStatusBar(web: code.editor, path: a, changed: (code.marks[root] ?? Marks()).files.count, unsaved: code.dirty.contains(a))
                }
            }
            .panel()
            .frame(minWidth: 300, maxWidth: .infinity)
            .padding(.leading, tree ? 3 : 0)
            .layoutPriority(1)
        }
        .overlay {
            if code.gotoLine {
                ZStack(alignment: .top) {
                    Theme.scrim.contentShape(Rectangle()).onTapGesture { code.gotoLine = false }
                    GoToLineView().padding(.top, Space.xxxl).transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.l))
                .transition(.opacity)
            }
        }
        .animation(Motion.fast, value: code.gotoLine)
        .overlay {
            if code.quickOpen {
                ZStack(alignment: .top) {
                    Theme.scrim.contentShape(Rectangle()).onTapGesture { code.quickOpen = false }
                    QuickOpenView(root: root).padding(.top, Space.xxxl).transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.l))
                .transition(.opacity)
            }
        }
        .animation(Motion.fast, value: code.quickOpen)
        .task(id: root) {
            code.appear(root)
            if code.changes.open { await code.changes.refresh(root) }
            while !Task.isCancelled {
                await pollPause(3)
                if Task.isCancelled { break }
                await code.refresh(root)
                if code.changes.open { await code.changes.refresh(root) }  // the one poll: no timer of its own
            }
        }
        .onChange(of: code.changes.open) {
            if code.changes.open { Task { await code.changes.refresh(root) } } else { code.changes.leave() }
        }
        .onDisappear { code.quickOpen = false; code.gotoLine = false; code.leave() }
        .alert("Could not save the file", isPresented: Binding(get: { code.problem != nil }, set: { if !$0 { code.problem = nil } })) {
            Button("OK") {}
        } message: { Text(code.problem ?? "") }
    }

    private func state(_ root: String) -> CodeModel.State { code.state(root) }

    private func message(_ text: String) -> some View {
        Text(text).font(.ui(.large)).foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg)
    }

    @ViewBuilder private func notice(_ active: String?) -> some View {
        let text: String = switch active.flatMap({ code.files[$0] }) {
        case nil: active == nil ? "No file open" : ""
        case .tooLarge?: "Too large to open: \(CodeFiles.sizeText(CodeFiles.size(active ?? "") ?? 0)), the limit is \(Preferences.shared[.editorMaxFileSizeMB, project: root]) MB"
        case .binary?: "Binary file"
        default: "Cannot read this file"
        }
        Group {
            if let active, code.files[active] == .tooLarge {
                EmptyState("doc.badge.ellipsis", text, action: ("Open Anyway", { code.openLarge(active) }))
            } else if active == nil {
                EmptyState("doc.text", "No file open. ⌘N starts a new one.", action: ("Go to File…", { code.quickOpen = true }))
            } else if !text.isEmpty {
                EmptyState("doc.questionmark", text)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg)
    }
}

/// Path relative to the project folder.
func relativePath(_ path: String, in root: String) -> String {
    path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
}
