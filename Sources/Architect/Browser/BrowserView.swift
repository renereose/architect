import SwiftUI

/// The Browser tab: the project's own pages with a console and network log beside them.
struct BrowserView: View {
    @Binding var project: Project
    @EnvironmentObject private var terminals: Terminals
    @EnvironmentObject private var model: BrowserModel
    @State private var cards: [RuntimeCard] = []

    private var servers: [BrowserServer] {
        Set(cards.flatMap(\.ports)).sorted().prefix(computer == nil ? .max : 40).map { p in
            BrowserServer(name: cards.first { $0.ports.contains(p) }?.name ?? "Server", port: p, here: computer.map { $0.ports[p] } ?? p)
        }
    }

    /// The paired one the project is on. Its servers are reached through the connection.
    private var computer: RemoteComputer? { Remote.shared.computer(of: project.id) }

    var body: some View {
        let _ = model.paths[project.id] = project.path  // so the project's own browser setting applies to its next tab
        let _ = computer.map { c in model.resolve[project.id] = { [weak c] in await c?.address($0) ?? $0 } }  // before its first tab is made
        BrowserContent(page: model.page(for: project.id), project: project.id, servers: servers) { task in
            if !project.tasks.contains(where: { $0.title == task.title }) { project.tasks.append(task) }
        }
            .task(id: project.activePath) {
                let roots = Array(Set([project.path, project.activePath]))
                while !Task.isCancelled {
                    let mine = terminals.sessions(of: project.id)
                    let found = await Task.detached { RuntimeScan.snapshot(roots: roots, sessions: mine) }.value
                        .filter { $0.name != "claude" }  // it listens on a port of its own that is not a page
                    if found != cards { cards = found }
                    let ports = Set(found.flatMap(\.ports))
                    // A page also calls its other servers, so they are all brought here.
                    if let computer { for p in ports.sorted().prefix(40) { _ = try? await computer.bring(p) } }
                    if !model.autoLoaded.contains(project.id), model.page(for: project.id).url == nil, ports.count == 1, let p = ports.first {
                        model.autoLoaded.insert(project.id)
                        model.page(for: project.id).go(String(p))
                    }
                    await pollPause(3)
                }
            }
    }
}
