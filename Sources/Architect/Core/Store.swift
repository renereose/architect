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
    /// Called with every hook payload, after the store has taken what it wants from it.
    var onHook: (([String: Any]) -> Void)?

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
        installHooks(in: project.path, claude: project.claude)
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

    /// Changes the command that starts Claude Code for a project; nil is `claude`. Our MCP server moves along,
    /// because each account keeps its own list of them.
    func setClaudeCommand(_ id: Project.ID, to command: String?) {
        guard let i = projects.firstIndex(where: { $0.id == id }), projects[i].claudeCommand != command else { return }
        let old = projects[i]
        projects[i].claudeCommand = command
        guard hookServer != nil, Preferences.shared.connectClaude else { return }
        folders(old).forEach { HookInstaller.registerMcp(project: $0, add: false, claude: old.claude) }
        install(projects[i])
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

    private func installAll() { projects.forEach(install) }

    private func install(_ p: Project) {
        installHooks(in: p.path, claude: p.claude)
        if let w = p.worktree { installHooks(in: w, claude: p.claude) }
    }

    private func uninstallHooks(_ p: Project) {
        folders(p).forEach { HookInstaller.uninstall(project: $0, claude: p.claude) }
    }

    /// The project's folder and every worktree: any of them may have been the active folder at some point.
    private func folders(_ p: Project) -> [String] {
        [p.path] + (Git.state(in: p.path)?.worktrees.map(\.path) ?? []).filter { $0 != p.path }
    }

    /// Starts listening for agent hooks and installs them in every project. Called once at launch.
    func startCapture() {
        guard hookServer == nil else { return }
        let server = HookServer { [weak self] payload in
            if payload["architect_mcp"] != nil {  // a tool call waits for its answer
                return DispatchQueue.main.sync { MainActor.assumeIsolated { self?.mcp(payload) } }
            }
            Task { @MainActor in self?.ingest(payload); self?.notify(payload); self?.onHook?(payload) }
            return nil
        }
        guard server.start() else { return }
        hookServer = server
        installAll()
    }

    /// Installs the hooks in a project's folder, or one that became its active worktree, unless that is switched off.
    func installHooks(in path: String, claude: String) {
        if hookServer != nil, Preferences.shared.connectClaude { HookInstaller.install(project: path, claude: claude) }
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
