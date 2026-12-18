import SwiftUI

/// ⌘P: type to filter the project's files, arrows to move, Return to open, Escape to close.
struct QuickOpenView: View {
    @EnvironmentObject private var code: CodeModel
    let root: String
    @State private var query = ""
    @State private var all: [String] = []
    @State private var picked = 0
    @FocusState private var focused: Bool

    private var results: [String] { CodeFiles.rank(query, in: all) }

    var body: some View {
        let list = results
        VStack(spacing: 0) {
            TextField("Go to File…", text: $query)
                .textFieldStyle(.plain).font(.ui(.large)).padding(Space.l)
                .focused($focused)
                .onSubmit { if list.indices.contains(picked) { choose(list[picked]) } }
                .onKeyPress(.downArrow) { picked = min(picked + 1, max(list.count - 1, 0)); return .handled }
                .onKeyPress(.upArrow) { picked = max(picked - 1, 0); return .handled }
                .onKeyPress(.escape) { code.quickOpen = false; return .handled }
                .onChange(of: query) { picked = 0 }
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element) { i, path in
                            HStack(spacing: Space.m) {
                                FileIcon(name: (path as NSString).lastPathComponent)
                                Text((path as NSString).lastPathComponent).foregroundStyle(Theme.primary)
                                Text((path as NSString).deletingLastPathComponent).foregroundStyle(Theme.secondary).truncationMode(.middle)
                                Spacer(minLength: 0)
                            }
                            .font(.ui(.body)).lineLimit(1).padding(.horizontal, Space.m).frame(height: Height.control)
                            .hoverRow(selected: i == picked).onTapGesture { choose(path) }
                            .id(path)
                        }
                    }
                    .padding(Space.s)
                }
                .onChange(of: picked) { if list.indices.contains(picked) { proxy.scrollTo(list[picked]) } }
            }
            .frame(maxHeight: 340)
        }
        .frame(width: 560)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Theme.focus.opacity(0.6)))
        .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
        .task(id: root) {
            focused = true
            let hidden = Preferences.shared[.editorHiddenFolders]
            all = await Task.detached { [root] in CodeFiles.candidates(in: root, hidden: hidden) }.value
        }
    }

    private func choose(_ rel: String) {
        code.quickOpen = false
        code.open(root + "/" + rel, in: root)
        code.editor.focus()
    }
}
