import Foundation

/// Holds every project and saves it to
/// ~/Library/Application Support/Architect/projects.json on each change.
@MainActor
final class Store: ObservableObject {
    @Published var projects: [Project] = [] {
        didSet { if !taking { record(since: oldValue); save() } }
    }
    /// Who the activity of the change being made is put down to: "you", or an agent while its call runs.
    private(set) var actor = "you"

    /// Nothing was ever saved here: this is the first run.
    let isNew: Bool
    /// Where projects.json went when it could not be read at launch. The window tells the owner.
    private(set) var unreadable: URL?
    private let fileURL: URL
    private var hookServer: HookServer?
    /// Set for the projects of a paired computer. They live there: nothing of them is written on this Mac.
    private(set) var far: Far?
    private(set) var there: FarProjects?
    private var taking = false

    init(far: Far) {
        self.far = far
        isNew = false
        fileURL = supportDir.appendingPathComponent("projects.json")  // never read or written
        there = FarProjects(far, self)
    }

    /// The projects as the paired computer has them now.
    func take(_ new: [Project]) {
        guard new != projects else { return }
        taking = true
        projects = new
        taking = false
    }

    init() {
        fileURL = supportDir.appendingPathComponent("projects.json")
        isNew = !FileManager.default.fileExists(atPath: fileURL.path)
        load()
        applyCycles()
        // Once a day at most, and not at all while the Mac sleeps: no timer.
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyCycles() }
        }
    }

    /// Ends dated cycles whose last day has passed (their unfinished tasks roll over) and makes the upcoming ones.
    func applyCycles(now: Date = Date()) {
        acting(as: "cycles") {
            for i in projects.indices {
                var p = projects[i]
                if p.applyCycles(now: now) { projects[i] = p }
            }
        }
    }

    /// `claude` is the project's Claude command, set before the hooks go in: they connect it to that command's account.
    @discardableResult
    func addProject(at url: URL, claude: String? = nil) -> Project.ID {
        if let existing = projects.first(where: { $0.path == url.path }) {
            return existing.id
        }
        var project = Project(name: url.lastPathComponent, path: url.path)
        project.claudeCommand = claude
        projects.append(project)
        installHooks(in: project.path, claude: project.claude)
        return project.id
    }

    func removeProject(_ id: Project.ID) {
        if let far, let own = far.project(id) { return far.send("remove_project", ["id": own]) }  // it tells that they changed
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
            // a starting Claude session waits for the board, which its hook prints into its context
            let answer = payload["hook_event_name"] as? String == "SessionStart"
                ? DispatchQueue.main.sync { MainActor.assumeIsolated { self?.sessionStart(payload) } } : nil
            Task { @MainActor in
                let session = (payload["session_id"] as? String).map { "claude · " + $0.prefix(8) } ?? "an agent"
                self?.acting(as: session) { self?.ingest(payload) }; self?.notify(payload)
                NotificationCenter.default.post(name: HookServer.received, object: nil, userInfo: payload)  // terminal status
            }
            return answer
        }
        guard server.start() else { return }
        hookServer = server
        installAll()
    }

    /// Runs a change to the board as `who`, for the tasks' activity.
    func acting<T>(as who: String, _ change: () -> T) -> T {
        let was = actor
        actor = who
        defer { actor = was }
        return change()
    }

    /// Numbers new tasks and writes what changed into their activity (see Project.record). Assigning inside
    /// didSet does not call didSet again.
    private func record(since old: [Project]) {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var next = projects
        for i in next.indices {
            next[i].addAccepted(since: before[next[i].id], now: Date())
            next[i].record(since: before[next[i].id], by: actor)
        }
        if next != projects { projects = next }
    }

    /// Installs the hooks in a project's folder, or one that became its active worktree, unless that is switched off.
    func installHooks(in path: String, claude: String) {
        if let far {
            guard Preferences.shared.connectClaude, !far.limited, let own = projects.first(where: { $0.activePath == path }).flatMap({ far.project($0.id) }) else { return }
            Task {  // the computer connects the folder it works in, so it has to know that first
                try? await there?.sync()
                _ = try? await far.ask("set_connected", ["id": own, "on": true])
            }
            return
        }
        if hookServer != nil, Preferences.shared.connectClaude { HookInstaller.install(project: path, claude: claude) }
    }

    private func load() {
        guard !isNew else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: fileURL), var decoded = try? decoder.decode([Project].self, from: data) {
            for i in decoded.indices { decoded[i].record(since: nil, by: "you") }  // ids and history for an older file
            projects = decoded
        } else {
            unreadable = setAside(fileURL)
        }
    }

    func save() {
        if let there { return there.changed() }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(projects) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
