import Foundation

/// Holds every project and saves it to
/// ~/Library/Application Support/Architect/projects.json on each change.
@MainActor
final class Store: ObservableObject {
    @Published var projects: [Project] = [] {
        didSet { save() }
    }

    private let fileURL: URL
    private var hookServer: HookServer?

    init() {
        fileURL = supportDir.appendingPathComponent("projects.json")
        load()
    }

    @discardableResult
    func addProject(at url: URL) -> Project.ID {
        if let existing = projects.first(where: { $0.path == url.path }) {
            return existing.id
        }
        let project = Project(name: url.lastPathComponent, path: url.path)
        projects.append(project)
        if hookServer != nil { HookInstaller.install(project: project.path) }
        return project.id
    }

    func removeProject(_ id: Project.ID) {
        if hookServer != nil, let p = projects.first(where: { $0.id == id }) {
            HookInstaller.uninstall(project: p.path)
            // also every worktree: any of them may have been the active folder at some point
            Git.state(in: p.path)?.worktrees.forEach { HookInstaller.uninstall(project: $0.path) }
        }
        projects.removeAll { $0.id == id }
    }


    /// Starts listening for agent hooks and installs them in every project. Called once at launch.
    func startCapture() {
        guard hookServer == nil else { return }
        let server = HookServer { [weak self] payload in
            if payload["architect_mcp"] != nil {  // a tool call waits for its answer
                return DispatchQueue.main.sync { MainActor.assumeIsolated { self?.mcp(payload) } }
            }
            Task { @MainActor in self?.ingest(payload) }
            return nil
        }
        guard server.start() else { return }
        hookServer = server
        projects.forEach { HookInstaller.install(project: $0.path); $0.worktree.map { HookInstaller.install(project: $0) } }
    }

    /// Installs the hooks in a folder that became a project's active worktree.
    func installHooks(in path: String) {
        if hookServer != nil { HookInstaller.install(project: path) }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([Project].self, from: data) {
            projects = decoded
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(projects) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
