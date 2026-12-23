import SwiftUI

/// The Architecture tab: the agent-written map, overlaid with what runs now.
struct ArchitectureView: View {
    let project: Project
    @Binding var tab: ProjectTab
    @EnvironmentObject private var terminals: Terminals
    @State private var loaded: Result<ArchFile, ArchProblem>?
    @State private var cards: [RuntimeCard] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if let loaded {
                HStack(alignment: .top, spacing: Space.xl) {
                    Text("Drawn from .architect/architecture.json, which an agent writes from the compose file, package scripts and imports, then overlaid with what is running now. Blue border is Docker, orange is a terminal or local process, grey is not running.")
                        .font(.ui(.large)).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Regenerate with Claude", action: generate)
                }
                switch loaded {
                case .success(let f): ArchGraphView(file: f, cards: cards)
                case .failure(let m): Text(m.text).font(.ui(.large)).foregroundStyle(Theme.secondary)
                }
            } else {
                EmptyState("square.stack.3d.up", "No architecture map yet. An agent can draw one from the compose file, package scripts and imports.",
                           action: ("Generate with Claude", generate))
            }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.bg)
        .task(id: project.activePath) {
            let root = project.activePath, roots = Array(Set([project.path, root]))
            while !Task.isCancelled {
                let mine = terminals.sessions(of: project.id)
                let (f, found) = await Task.detached { (ArchScan.load(root), RuntimeScan.snapshot(roots: roots, sessions: mine)) }.value
                if f != loaded { loaded = f }
                if found != cards { cards = found }
                await pollPause(3)
            }
        }
    }

    private func generate() {
        guard terminals.startClaude(in: project, prompt: ArchScan.prompt, name: "Architecture map") != nil else { return }
        tab = .sessions
    }
}
