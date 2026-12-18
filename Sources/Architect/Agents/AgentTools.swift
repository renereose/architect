import Foundation

extension Store {
    /// One tool call from the MCP bridge (see McpServer): {"architect_mcp": tool, "cwd", "client", "args"}.
    /// Answers {"text": …, "error": Bool} as JSON.
    func mcp(_ p: [String: Any]) -> Data {
        func reply(_ text: String, error: Bool = false) -> Data {
            (try? JSONSerialization.data(withJSONObject: ["text": text, "error": error])) ?? Data()
        }
        guard let tool = p["architect_mcp"] as? String, let cwd = p["cwd"] as? String, let i = project(forCwd: cwd) else {
            return reply("This folder is not a project in Architect, so nothing was recorded.", error: true)
        }
        let args = p["args"] as? [String: Any] ?? [:]
        func text(_ key: String) -> String { (args[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let source = "From \(p["client"] as? String ?? "an agent")"
        func short(_ id: UUID) -> String { String(id.uuidString.prefix(8)).lowercased() }

        switch tool {
        case "add_task":
            let title = text("title")
            guard !title.isEmpty else { return reply("A task needs a title.", error: true) }
            if let same = projects[i].tasks.first(where: { $0.title == title && $0.status != .done }) {
                return reply("Already on the board as \(short(same.id)) (\(same.status.rawValue)); nothing added.")
            }
            let task = TaskItem(title: String(title.prefix(300)), status: .inbox, source: source,
                                detail: text("detail").isEmpty ? nil : text("detail"))
            projects[i].tasks.append(task)
            return reply("Filed as \(short(task.id)) in From agents.")

        case "list_tasks":
            let filter = text("status")
            guard filter.isEmpty || TaskStatus(rawValue: filter) != nil else {
                return reply("Unknown status \"\(filter)\". Use inbox, ready, dev, review or done.", error: true)
            }
            let lines = projects[i].tasks.filter { filter.isEmpty || $0.status.rawValue == filter }.map(Self.line)
            return reply(lines.isEmpty ? "No tasks." : lines.joined(separator: "\n"))

        case "update_task":
            let id = text("id").lowercased()
            guard let status = TaskStatus(rawValue: text("status")), status != .inbox else {
                return reply("Status must be ready, dev, review or done.", error: true)
            }
            let matches = projects[i].tasks.indices.filter { !id.isEmpty && projects[i].tasks[$0].id.uuidString.lowercased().hasPrefix(id) }
            guard matches.count == 1, let t = matches.first else {
                return reply(matches.isEmpty ? "No task with id \(id). Call list_tasks for the ids." : "Id \(id) matches several tasks; use more characters.", error: true)
            }
            projects[i].tasks[t].status = status
            return reply("\(short(projects[i].tasks[t].id)) is now in \(status.title).")

        case "propose_decision":
            let title = text("title")
            guard !title.isEmpty else { return reply("A decision needs a title.", error: true) }
            if let same = projects[i].decisions.first(where: { $0.title == title }) {
                return reply("Already recorded as \(same.status.rawValue); nothing added.")
            }
            projects[i].decisions.append(Decision(title: String(title.prefix(300)), rationale: text("rationale"), status: .proposed, source: source))
            return reply("Recorded as proposed. The owner accepts or rejects it in Architect.")

        default:
            return reply("Unknown tool \(tool).", error: true)
        }
    }

    /// A task as agents see it: short id, column, title.
    static func line(_ t: TaskItem) -> String { "\(String(t.id.uuidString.prefix(8)).lowercased()) [\(t.status.rawValue)] \(t.title)" }

    /// What a Claude session that starts in a project is told, as its SessionStart hook prints it into its context:
    /// the open tasks, at most 20 with work in progress first, and the board rule. Nil outside every project.
    func sessionStart(_ p: [String: Any]) -> Data? {
        guard let cwd = p["cwd"] as? String, let i = project(forCwd: cwd) else { return nil }
        let order = ["dev", "ready", "review", "inbox"]
        func rank(_ t: TaskItem) -> Int { order.firstIndex(of: t.status.rawValue) ?? order.count }
        let open = projects[i].tasks.enumerated().filter { $0.element.status != .done }
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        var text = open.isEmpty ? "No open tasks on this project's Architect board."
            : "Open tasks on this project's Architect board (id [column] title):\n" + open.prefix(20).map(Self.line).joined(separator: "\n")
        if open.count > 20 { text += "\n… and \(open.count - 20) more: list_tasks shows them all." }
        return Data((text + "\n" + McpServer.boardRule + "\n").utf8)
    }
}
