import SwiftUI

struct SessionsView: View {
    @EnvironmentObject private var terminals: Terminals
    let project: Project

    var body: some View {
        let columns = terminals.columns(project.id)
        let count = columns.reduce(0) { $0 + $1.ids.count }
        let focus = terminals.focusedPane(project.id)
        Group {
            if columns.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "terminal").font(.system(size: 26)).foregroundStyle(Theme.secondary)
                    Text("No terminal open in this project").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    Button("New terminal") { terminals.newTerminal(in: project.id) }.buttonStyle(ArchButton(primary: true))
                    let ended = terminals.resumable(project)
                    if !ended.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Claude sessions to resume").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                                .padding(.leading, 10).padding(.bottom, 2)
                            ForEach(ended.prefix(8)) { ResumeRow(session: $0, project: project) }
                        }
                        .frame(width: 340).padding(.top, 12)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else {
                // Columns side by side, each a stack of panes. A column keeps its identity, so no terminal ever moves to another host view.
                HSplitView {
                    ForEach(columns) { column in
                        VSplitView {
                            ForEach(column.ids, id: \.self) { id in
                                TerminalPane(project: project, id: id, focused: id == focus, outlined: id == focus && count > 1)
                                    .frame(minWidth: 240, minHeight: 120)
                                    .padding(.top, id == column.ids.first ? 0 : 3).padding(.bottom, id == column.ids.last ? 0 : 3)
                            }
                        }
                        .padding(.leading, column.id == columns.first?.id ? 0 : 3).padding(.trailing, column.id == columns.last?.id ? 0 : 3)
                    }
                }
            }
        }
        // Whatever finished in these panes has now been seen.
        .onAppear { terminals.seen() }
        .onChange(of: columns) { terminals.seen() }
    }
}
