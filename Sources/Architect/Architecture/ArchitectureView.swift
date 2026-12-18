import SwiftUI

/// The Architecture tab: the agent-written map, overlaid with what runs now.
struct ArchitectureView: View {
    let project: Project
    @Binding var tab: ProjectTab
    @EnvironmentObject private var terminals: Terminals
    @State private var loaded: Result<ArchFile, ArchProblem>?
    @State private var cards: [RuntimeCard] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let loaded {
                HStack(alignment: .top, spacing: 16) {
                    Text("Drawn from .architect/architecture.json, which an agent writes from the compose file, package scripts and imports, then overlaid with what is running now. Blue border is Docker, orange is a terminal or local process, grey is not running.")
                        .font(.system(size: 13)).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Regenerate with Claude", action: generate)
                }
                switch loaded {
                case .success(let f): ArchGraphView(file: f, cards: cards)
                case .failure(let m): Text(m.text).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
            } else {
                VStack(spacing: 14) {
                    Text("No architecture map yet. An agent can draw one from the compose file, package scripts and imports.")
                        .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    Button("Generate with Claude", action: generate).buttonStyle(ArchButton(primary: true))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20)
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
        terminals.startClaude(in: project, prompt: ArchScan.prompt, name: "Architecture map")
        tab = .sessions
    }
}
