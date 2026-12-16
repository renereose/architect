import SwiftUI

struct SessionsView: View {
    @EnvironmentObject private var terminals: Terminals
    let project: Project

    var body: some View {
        let ids = terminals.paneIDs(project.id)
        let focus = terminals.focusedPane(project.id)
        Group {
            if ids.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "terminal").font(.system(size: 26)).foregroundStyle(Theme.secondary)
                    Text("No terminal open in this project").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    Button("New terminal") { terminals.newTerminal(in: project.id, after: nil) }.buttonStyle(ArchButton(primary: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else {
                HSplitView {
                    ForEach(ids, id: \.self) { id in
                        TerminalPane(project: project, id: id, focused: id == focus, outlined: id == focus && ids.count > 1)
                            .frame(minWidth: 240)
                            .padding(.leading, id == ids.first ? 0 : 3).padding(.trailing, id == ids.last ? 0 : 3)
                    }
                }
            }
        }
    }
}
