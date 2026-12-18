import AppKit

/// What a panel's page may ask of the app, as `architect.*` (see plugins/example-panel-plugin/README.md). Every call
/// is checked here against what the owner granted the plugin, read again at each call, so taking a permission back
/// works at once. A call without its permission is refused with an error the page can read.
@MainActor
final class PluginBridge {
    enum RunAnswer { case once, always, no }

    /// Each call, and the permission it needs (nil: none).
    static let calls: [String: String?] = [
        "project": nil, "theme": nil, "permissions": nil,
        "tasks.list": "tasks:read", "tasks.add": "tasks:write", "tasks.setStatus": "tasks:write",
        "files.open": "files:read", "terminal.run": "terminal:run",
    ]
    /// Each event, and the permission needed to receive it.
    static let events: [String: String?] = ["taskChanged": "tasks:read", "fileSaved": "files:read", "agentStopped": nil, "theme": nil]

    let panel: MountedPanel
    let projectID: UUID
    let store: Store
    let manager: PluginManager
    /// Asks the owner whether to run a line; the self-test answers for itself.
    var ask: (String, MountedPanel) -> RunAnswer = PluginBridge.askOwner
    var openFile: (String, Int?, Project) -> Void = { _, _, _ in }
    var runLine: (String, Project) -> Void = { _, _ in }
    /// One question at a time, across all panels: a page that asks again while one is open is refused.
    private static var asking = false

    init(panel: MountedPanel, project: UUID, store: Store, manager: PluginManager) {
        self.panel = panel
        projectID = project
        self.store = store
        self.manager = manager
    }

    struct Refused: Error { let text: String }

    var granted: Set<String> { manager.granted(panel.plugin) }

    func may(event: String) -> Bool {
        guard let needed = Self.events[event] else { return false }
        return needed.map(granted.contains) ?? true
    }

    /// One call from the page. Values come back as JSON types.
    func call(_ name: String, _ args: [String: Any]) -> Result<Any, Refused> {
        guard let needed = Self.calls[name] else { return .failure(Refused(text: "There is no call \(name).")) }
        if let needed, !granted.contains(needed) {
            return .failure(Refused(text: "Not allowed: \(panel.title) was not granted \(needed)."))
        }
        guard let i = store.projects.firstIndex(where: { $0.id == projectID }) else { return .failure(Refused(text: "The project is gone.")) }
        let p = store.projects[i]
        func text(_ key: String) -> String { (args[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        switch name {
        case "project":
            return .success(["name": p.name, "folder": p.path, "activeFolder": p.activePath, "key": p.taskKey,
                             "panel": panel.panel.id, "where": panel.panel.place.rawValue])
        case "theme":
            return .success(Self.theme(Theme.palette))
        case "permissions":
            return .success(granted.sorted())
        case "tasks.list":
            return .success(p.tasks.map { Self.json($0, in: p) })
        case "tasks.add":
            let title = text("title"), detail = text("detail"), status = text("status")
            guard !title.isEmpty, title.count <= 300 else { return .failure(Refused(text: "A task needs a title of 1 to 300 characters.")) }
            guard detail.count <= 20_000 else { return .failure(Refused(text: "The detail is longer than 20,000 characters.")) }
            guard status.isEmpty || TaskStatus(rawValue: status) != nil else { return .failure(Refused(text: "Status must be one of \(TaskEdit.statuses).")) }
            let task = TaskItem(title: title, status: TaskStatus(rawValue: status) ?? .inbox, source: "From plugin \(panel.title)",
                                detail: detail.isEmpty ? nil : detail)
            store.acting(as: who) { store.projects[i].tasks.append(task) }
            guard let added = store.projects[i].tasks.first(where: { $0.id == task.id }) else { return .failure(Refused(text: "It was not added.")) }
            return .success(Self.json(added, in: store.projects[i]))
        case "tasks.setStatus":
            guard let status = TaskStatus(rawValue: text("status")), status != .inbox else {
                return .failure(Refused(text: "Status must be one of \(TaskEdit.statuses.replacingOccurrences(of: "inbox, ", with: ""))."))
            }
            switch TaskEdit(args: ["id": text("id")], project: p).find("id") {
            case .failure(let problem): return .failure(Refused(text: problem.text))
            case .success(let t):
                var tasks = p.tasks
                tasks[t].status = status
                if status != .dev { tasks[t].session = nil }
                store.acting(as: who) { store.projects[i].tasks = tasks }
                return .success(Self.json(store.projects[i].tasks[t], in: store.projects[i]))
            }
        case "files.open":
            guard let path = Self.inside(text("path"), root: p.activePath) else {
                return .failure(Refused(text: "There is no such file in the project's folder."))
            }
            let line = (args["line"] as? NSNumber)?.intValue
            openFile(path, line.map { max(1, $0) }, p)
            return .success(true)
        case "terminal.run":
            let line = text("line")
            guard !line.isEmpty, line.count <= 2000, line.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
                return .failure(Refused(text: "Give one line of shell, up to 2,000 characters, without line breaks or control characters."))
            }
            if !manager.lineAllowed(panel.plugin, line) {
                guard !Self.asking else { return .failure(Refused(text: "The owner is answering another request; try again.")) }
                Self.asking = true
                let answer = ask(line, panel)
                Self.asking = false
                switch answer {
                case .no: return .failure(Refused(text: "The owner did not run it."))
                case .always: manager.allowLine(panel.plugin, line)
                case .once: break
                }
            }
            runLine(line, p)
            return .success(true)
        default:
            return .failure(Refused(text: "There is no call \(name)."))
        }
    }

    /// Who a change to the board is put down to.
    var who: String { "plugin · \(panel.title)" }

    static func json(_ t: TaskItem, in p: Project) -> [String: Any] {
        ["id": p.ref(t), "title": t.title, "status": t.status.rawValue, "priority": t.priority.rawValue, "labels": t.labels]
    }

    static func theme(_ p: Palette) -> [String: Any] { ["dark": p.dark, "colors": p.css] }

    /// `path`, relative to `root` or absolute, when it names a file inside `root` once links are followed.
    static func inside(_ path: String, root: String) -> String? {
        guard !path.isEmpty, path.count <= 4096, !path.contains("\0") else { return nil }
        let base = URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL
        let url = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : base.appendingPathComponent(path)).standardizedFileURL
        guard url.path.hasPrefix(base.path + "/") else { return nil }
        let real = url.resolvingSymlinksInPath().path, realBase = base.resolvingSymlinksInPath().path
        var isDir: ObjCBool = false
        guard real.hasPrefix(realBase + "/"), FileManager.default.fileExists(atPath: real, isDirectory: &isDir), !isDir.boolValue else { return nil }
        return url.path
    }

    /// The question for a line a panel wants to run: the exact line, and whether to remember it.
    static func askOwner(_ line: String, _ panel: MountedPanel) -> RunAnswer {
        let alert = NSAlert()
        alert.messageText = "\(panel.title) wants to run this line in a new terminal"
        alert.informativeText = line + "\n\nIt runs as you, with your files and your network."
        alert.addButton(withTitle: "Run")
        alert.addButton(withTitle: "Don't Run")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Always run this exact line without asking"
        let r = alert.runModal()
        guard r == .alertFirstButtonReturn else { return .no }
        return alert.suppressionButton?.state == .on ? .always : .once
    }
}
