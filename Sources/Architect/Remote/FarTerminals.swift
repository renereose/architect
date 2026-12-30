import AppKit

/// The terminals of a paired computer. It tells which run and what Claude does in them; no daemon of this Mac is asked.
extension Terminals {
    /// Its terminals as this Mac lists its own. Nil without a connection.
    func farList(_ far: Far) async -> [SessionInfo]? {
        if far.limited { return [] }
        guard let all = try? await far.ask("list_terminals") as? [[String: Any]] else { return nil }
        return all.compactMap { t in
            guard let id = t["id"] as? String, let project = t["project"] as? String else { return nil }
            let claude = work[id].map { $0.status != .exited } ?? false, name = t["name"] as? String ?? ""
            // The names it gives by itself say nothing; the folder or Claude's topic does.
            let given = name.range(of: #"^(Terminal|Claude|Shell)( \d+)?$"#, options: .regularExpression) == nil && !name.isEmpty
            return SessionInfo(id: id, project: RemoteKey(far.id, project).uuid.uuidString, cwd: FarPath.here(t["cwd"] as? String ?? "", on: far.id),
                               title: claude ? "claude" : "powershell", pid: 0,
                               topic: store?.projects.flatMap { $0.claudeSessions ?? [] }.last { $0.terminal == id && $0.running }?.name,
                               name: given ? name : nil, dir: nil, busy: claude)
        }
    }

    /// False, after saying why, when the computer shares only folders with this Mac.
    func mayRun() -> Bool {
        guard let far, far.limited else { return true }
        Toast.shared.show("\(Remote.shared.computer(far)?.name ?? "That computer") shares only some folders with this Mac, so terminals and Claude can't run there.", icon: "lock")
        return false
    }

    /// The computer is connected: what Claude does in each terminal, then the terminals.
    func farBegin(_ far: Far) async {
        let all = far.limited ? [:] : (try? await far.ask("work_statuses")) as? [String: String] ?? [:]
        for (id, s) in all { if let s = WorkState.Status(far: s) { set(WorkState(status: s), of: id) } }
        await refresh()
    }

    /// An event of its work.rs. Returns what is worth a notice, with the project it is in.
    func farHeard(_ e: [String: Any]) -> (event: [String: Any], project: UUID)? {
        guard let id = e["terminal"] as? String, let status = (e["status"] as? String).flatMap(WorkState.Status.init(far:)) else { return nil }
        let was = work[id]?.status, ended = status == .exited
        set(WorkState(status: status, seen: status == .working || status == .needsInput), of: id)
        if e["event"] as? String == "SessionStart", let session = e["session"] as? String { farStarted(session, in: id) }
        if (was == nil || was == .exited) != ended || was == nil { Task { await refresh() } }  // it is Claude's terminal now, or no longer
        guard let s = sessions.first(where: { $0.id == id }), let project = UUID(uuidString: s.project) else { return nil }
        return (["hook_event_name": e["event"] as? String ?? "", "architect_terminal": id], project)
    }

    /// "Send to dev" there. The prompt has only the task's id: its words may be an agent's, and Windows' shells read more
    /// than one kind of quote. Claude gets the rest with get_task. Every other prompt is this app's own.
    static func farPrompt(_ prompt: String, task: TaskItem?, in project: Project, with: String) -> [String] {
        let text = task.map { t in
            "Do task \(project.ref(t)) of this project's Architect board. First read it with the get_task tool of the architect MCP server."
                + (t.isPlanStep ? " Its description holds a whole plan: do only the step in its title." : "")
        } ?? prompt.replacingOccurrences(of: "\"", with: "") + " The JSON is strict: every key and every text value is in double quotes."
        let with = SendWith.clean(with) ?? ""
        return (with.isEmpty || with.hasPrefix("/") ? [] : ["--agent", with]) + ["--", (with.hasPrefix("/") ? with + " " : "") + text]
    }
}

private extension WorkState.Status {
    init?(far: String) {
        switch far {
        case "working": self = .working
        case "needsInput": self = .needsInput
        case "ready": self = .ready
        case "exited": self = .exited
        default: return nil
        }
    }
}
