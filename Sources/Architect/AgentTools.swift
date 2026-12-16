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
            let lines = projects[i].tasks.filter { filter.isEmpty || $0.status.rawValue == filter }
                .map { "\(short($0.id)) [\($0.status.rawValue)] \($0.title)" }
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
}
