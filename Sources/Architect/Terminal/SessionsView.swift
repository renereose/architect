import SwiftUI

/// A project's terminals as panes: a tree of splits side by side and on top of each other, sized by shares that the
/// gaps between them change when dragged. All panes sit in one list keyed by session, so a pane moved elsewhere in the
/// tree keeps its view, and no terminal ever moves to another host view. A zoomed pane is the only one drawn; the
/// others keep their size.
struct SessionsView: View {
    @EnvironmentObject private var terminals: Terminals
    @EnvironmentObject private var code: CodeModel
    @AppStorage("tab") private var tab: ProjectTab = .tasks
    let project: Project
    static let gap: CGFloat = 6

    var body: some View {
        let layout = terminals.layout(project.id)
        Group {
            if layout == nil {
                VStack(spacing: Space.l) {
                    EmptyState("terminal", "No terminal open in this project.", action: ("New Terminal", { terminals.newTerminal(in: project.id) }))
                        .frame(maxHeight: 220)
                    let ended = terminals.resumable(project)
                    if !ended.isEmpty {
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            Text("Claude sessions to resume").font(.ui(.caption, .semibold)).foregroundStyle(Theme.secondary)
                                .padding(.leading, Space.m).padding(.bottom, Space.xxs)
                            ForEach(ended.prefix(8)) { ResumeRow(session: $0, project: project) }
                        }
                        .frame(width: 340)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else if terminals.loaded {
                GeometryReader { geo in panes(layout!, in: geo.size) }
            } else {  // the saved panes; a pane would start its terminal anew before the daemon says which still run
                Color.clear.panel()
            }
        }
        .renameTerminal($terminals.renaming)
        .onReceive(NotificationCenter.default.publisher(for: Terminals.openFile)) { n in
            guard let path = n.userInfo?["path"] as? String else { return }
            code.open(path, in: project.activePath)
            tab = .code
            if let line = n.userInfo?["line"] as? Int {
                let column = n.userInfo?["column"] as? Int ?? 1
                Task { await code.editor.reveal(path, line: line, column: column) }
            }
        }
    }

    private func panes(_ layout: PaneNode, in size: CGSize) -> some View {
        let frames = layout.frames(in: size, gap: Self.gap)
        let zoomed = terminals.zoomedPane(project.id)
        let shown = zoomed.map { [$0] } ?? layout.ids
        let focus = terminals.focusedPane(project.id)
        return ZStack(alignment: .topLeading) {
            ForEach(shown, id: \.self) { id in
                let f = id == zoomed ? CGRect(origin: .zero, size: size) : frames[id] ?? .zero
                TerminalPane(project: project, id: id, focused: id == focus, alone: shown.count == 1, zoomed: id == zoomed, size: f.size)
                    .frame(width: f.width, height: f.height)
                    .position(x: f.midX, y: f.midY)
            }
            if zoomed == nil {
                ForEach(layout.gaps(in: size, gap: Self.gap)) { g in
                    PaneDivider(vertical: g.row, sizes: g.sizes) { terminals.share(project.id, split: g.split, at: g.index, $0) }
                        .frame(width: g.row ? g.frame.width + 2 : g.frame.width, height: g.row ? g.frame.height : g.frame.height + 2)
                        .position(x: g.frame.midX, y: g.frame.midY)
                }
            }
        }
    }
}
