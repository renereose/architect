import Foundation

/// Holds every project and saves it to
/// ~/Library/Application Support/Architect/projects.json on each change.
@MainActor
final class Store: ObservableObject {
    @Published var projects: [Project] = [] {
        didSet { save() }
    }

    /// Nothing was ever saved here: this is the first run.
    let isNew: Bool
    /// Where projects.json went when it could not be read at launch. The window tells the owner.
    private(set) var unreadable: URL?
    private let fileURL: URL
    private var hookServer: HookServer?

    init() {
        fileURL = supportDir.appendingPathComponent("projects.json")
        isNew = !FileManager.default.fileExists(atPath: fileURL.path)
        load()
    }

    @discardableResult
    func addProject(at url: URL) -> Project.ID {
        if let existing = projects.first(where: { $0.path == url.path }) {
            return existing.id
        }
        let project = Project(name: url.lastPathComponent, path: url.path)
        projects.append(project)
        installHooks(in: project.path)
        return project.id
    }

    func removeProject(_ id: Project.ID) {
        if hookServer != nil, let p = projects.first(where: { $0.id == id }) { uninstallHooks(p) }
        projects.removeAll { $0.id == id }
    }

    func renameProject(_ id: Project.ID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[i].name = name
    }

    /// Moves a project up (-1) or down (1) in the sidebar.
    func moveProject(_ id: Project.ID, by step: Int) {
        guard let i = projects.firstIndex(where: { $0.id == id }), projects.indices.contains(i + step) else { return }
        projects.swapAt(i, i + step)
    }

    /// Sets up every project for Claude Code, or takes that out of every project again.
    func connectClaude(_ on: Bool) {
        Preferences.shared.connectClaude = on
        if on { installAll() } else if hookServer != nil { projects.forEach(uninstallHooks) }
    }

    private func installAll() {
        projects.forEach { installHooks(in: $0.path); $0.worktree.map(installHooks) }
    }

    private func uninstallHooks(_ p: Project) {
        HookInstaller.uninstall(project: p.path)
        // also every worktree: any of them may have been the active folder at some point
        Git.state(in: p.path)?.worktrees.forEach { HookInstaller.uninstall(project: $0.path) }
    }

    /// Starts listening for agent hooks and installs them in every project. Called once at launch.
    func startCapture() {
        guard hookServer == nil else { return }
        let server = HookServer { [weak self] payload in
            if payload["architect_mcp"] != nil {  // a tool call waits for its answer
                return DispatchQueue.main.sync { MainActor.assumeIsolated { self?.mcp(payload) } }
            }
            // a starting Claude session waits for the board, which its hook prints into its context
            let answer = payload["hook_event_name"] as? String == "SessionStart"
                ? DispatchQueue.main.sync { MainActor.assumeIsolated { self?.sessionStart(payload) } } : nil
            Task { @MainActor in
                self?.ingest(payload); self?.notify(payload)
                NotificationCenter.default.post(name: HookServer.received, object: nil, userInfo: payload)  // terminal status
            }
            return answer
        }
        guard server.start() else { return }
        hookServer = server
        installAll()
    }

    /// Installs the hooks in a project's folder, or one that became its active worktree, unless that is switched off.
    func installHooks(in path: String) {
        if hookServer != nil, Preferences.shared.connectClaude { HookInstaller.install(project: path) }
    }

    private func load() {
        guard !isNew else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: fileURL), let decoded = try? decoder.decode([Project].self, from: data) {
            projects = decoded
        } else {
            unreadable = setAside(fileURL)
        }
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(projects) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
