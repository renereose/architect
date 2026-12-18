import SwiftUI

/// A project's terminals as panes: columns side by side, each a stack, sized by shares that the gaps between them
/// change when dragged. All panes sit in one list keyed by session, so a pane moved to another column keeps its view,
/// and no terminal ever moves to another host view. A zoomed pane is the only one drawn; the others keep their size.
struct SessionsView: View {
    @EnvironmentObject private var terminals: Terminals
    @EnvironmentObject private var code: CodeModel
    @AppStorage("tab") private var tab: ProjectTab = .tasks
    let project: Project
    static let gap: CGFloat = 6

    var body: some View {
        let columns = terminals.columns(project.id)
        Group {
            if columns.isEmpty {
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
            } else {
                GeometryReader { geo in panes(columns, in: geo.size) }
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

    private func panes(_ columns: [PaneColumn], in size: CGSize) -> some View {
        let frames = columns.frames(in: size, gap: Self.gap)
        let zoomed = terminals.zoomedPane(project.id)
        let shown = zoomed.map { [$0] } ?? columns.flatMap(\.ids)
        let focus = terminals.focusedPane(project.id)
        return ZStack(alignment: .topLeading) {
            ForEach(shown, id: \.self) { id in
                let f = id == zoomed ? CGRect(origin: .zero, size: size) : frames[id] ?? .zero
                TerminalPane(project: project, id: id, focused: id == focus, alone: shown.count == 1, zoomed: id == zoomed, size: f.size)
                    .frame(width: f.width, height: f.height)
                    .position(x: f.midX, y: f.midY)
            }
            if zoomed == nil { dividers(columns, frames, size) }
        }
    }

    @ViewBuilder private func dividers(_ columns: [PaneColumn], _ frames: [String: CGRect], _ size: CGSize) -> some View {
        ForEach(Array(columns.enumerated()), id: \.element.id) { c, column in
            let first = frames[column.ids[0]] ?? .zero
            if c + 1 < columns.count, let next = frames[columns[c + 1].ids[0]] {
                PaneDivider(vertical: true, sizes: (first.width, next.width)) { terminals.share(project.id, column: c, $0) }
                    .frame(width: Self.gap + 2, height: size.height)
                    .position(x: first.maxX + Self.gap / 2, y: size.height / 2)
            }
            ForEach(Array(column.ids.dropLast().enumerated()), id: \.element) { r, id in
                if let a = frames[id], let b = frames[column.ids[r + 1]] {
                    PaneDivider(vertical: false, sizes: (a.height, b.height)) { terminals.share(project.id, column: c, row: r, $0) }
                        .frame(width: a.width, height: Self.gap + 2)
                        .position(x: a.midX, y: a.maxY + Self.gap / 2)
                }
            }
        }
    }
}
