import SwiftUI

/// The Runtime tab: containers, terminal processes and local servers that belong to this project.
struct RuntimeView: View {
    let project: Project
    @Binding var tab: ProjectTab
    @EnvironmentObject private var terminals: Terminals
    @State private var cards: [RuntimeCard] = []
    @State private var tick = 0

    var body: some View {
        ScrollView {
            if cards.isEmpty {
                Text("Nothing is running for this project. Containers started with compose from this folder, processes in its terminals and local servers show up here.")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary).padding(20).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12, alignment: .top)], spacing: 12) {
                    ForEach(cards) { c in
                        RuntimeCardView(card: c, open: { c in
                            if let s = c.session { terminals.show(s, in: project.id); tab = .sessions }
                        }, done: { tick += 1 })
                    }
                }.padding(20)
            }
        }
        .background(Theme.bg)
        .task(id: "\(project.activePath)\(tick)") {
            let roots = Array(Set([project.path, project.activePath]))
            while !Task.isCancelled {
                let mine = terminals.sessions(of: project.id)
                let found = await Task.detached { RuntimeScan.snapshot(roots: roots, sessions: mine) }.value
                if found != cards { cards = found }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}
