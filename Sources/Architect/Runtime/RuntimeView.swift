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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: Space.l, alignment: .top)], spacing: Space.l) {
                ForEach(cards) { c in
                    RuntimeCardView(card: c, root: project.path, open: { c in
                        if let s = c.session { terminals.show(s, in: project.id); tab = .sessions }
                    }, done: { tick += 1 })
                }
            }.padding(Space.xl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if cards.isEmpty {
                EmptyState("bolt.horizontal", "Nothing is running for this project. Compose containers from this folder, processes in its terminals and local servers show up here.")
            }
        }
        .background(Theme.bg)
        .task(id: "\(project.activePath)\(tick)") {
            let roots = Array(Set([project.path, project.activePath]))
            while !Task.isCancelled {
                let mine = terminals.sessions(of: project.id)
                let found = await Task.detached { RuntimeScan.snapshot(roots: roots, sessions: mine) }.value
                if found != cards { cards = found }
                await pollPause(3)
            }
        }
    }
}
