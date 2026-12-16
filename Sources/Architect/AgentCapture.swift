import Foundation

/// One todo, task or plan step an agent wrote.
struct CapturedItem: Equatable {
    var key: String       // identifies the item within its session
    var title: String
    var detail: String?
    var completed: Bool
}

enum AgentCapture {
    /// Hook payload to (cwd, session, items). Nil when the payload is not one we capture.
    /// Shapes seen from Claude Code 2.1.347: TaskCreate {subject, description} with response task.id,
    /// TaskUpdate {taskId, status}. TodoWrite {todos:[{content,status}]} and ExitPlanMode {plan} are from the
    /// hooks documentation: headless runs of this version do not offer them.
    static func parse(_ p: [String: Any]) -> (cwd: String, session: String, items: [CapturedItem])? {
        guard p["hook_event_name"] as? String == "PostToolUse", let cwd = p["cwd"] as? String,
              let session = p["session_id"] as? String, let tool = p["tool_name"] as? String else { return nil }
        let input = p["tool_input"] as? [String: Any] ?? [:]
        let response = p["tool_response"] as? [String: Any] ?? [:]
        var items = [CapturedItem]()
        switch tool {
        case "TaskCreate":
            // the id comes from the response; without it we cannot tell later updates apart
            if let title = input["subject"] as? String, let id = (response["task"] as? [String: Any])?["id"] {
                items = [CapturedItem(key: "task:\(id)", title: title, detail: input["description"] as? String, completed: false)]
            }
        case "TaskUpdate":
            if input["status"] as? String == "completed", let id = input["taskId"] {
                items = [CapturedItem(key: "task:\(id)", title: "", detail: nil, completed: true)]
            }
        case "TodoWrite":
            items = (input["todos"] as? [[String: Any]] ?? []).compactMap { t in
                guard let c = t["content"] as? String else { return nil }
                return CapturedItem(key: "todo:\(c)", title: c, detail: nil, completed: t["status"] as? String == "completed")
            }
        case "ExitPlanMode":
            if let plan = input["plan"] as? String { items = planItems(plan) }
        default: return nil
        }
        return items.isEmpty ? nil : (cwd, session, items)
    }

    // ponytail: only top-level "1. step" / "1) step" lines count, so a plan written as bullets or prose becomes one
    // task titled with its first heading; the same step text in two plans of one session is treated as one item.
    static func planItems(_ plan: String) -> [CapturedItem] {
        let lines = plan.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var steps = [String]()
        for line in lines {
            guard let r = line.range(of: #"^\d+[.)]\s+\S"#, options: .regularExpression) else { continue }
            let text = line[r.lowerBound...].drop { $0.isNumber }.dropFirst().trimmingCharacters(in: .whitespaces)
            steps.append(text.replacingOccurrences(of: "**", with: ""))
        }
        if steps.isEmpty {
            let first = lines.first { $0.hasPrefix("#") }.map { String($0.drop { $0 == "#" }) } ?? lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
            let title = first.trimmingCharacters(in: .whitespaces)
            steps = title.isEmpty ? [] : [title]
        }
        return steps.prefix(20).map { CapturedItem(key: "plan:\($0)", title: $0, detail: plan, completed: false) }
    }
}

extension Store {
    /// The project whose path is the longest prefix of `cwd`, comparing real paths (/tmp is /private/tmp).
    /// A `cwd` in a git worktree outside the project's folder belongs to the project of its main checkout.
    func project(forCwd cwd: String) -> Int? {
        func match(_ c: String) -> Int? {
            projects.indices.filter { let p = projects[$0].path.realPath; return c == p || c.hasPrefix(p + "/") }
                .max { projects[$0].path.count < projects[$1].path.count }
        }
        return match(cwd.realPath) ?? Git.mainCheckout(of: cwd).flatMap { match($0.realPath) }
    }

    func ingest(_ payload: [String: Any]) {
        guard let (cwd, session, items) = AgentCapture.parse(payload), let i = project(forCwd: cwd) else { return }
        var tasks = projects[i].tasks
        for item in items {
            let key = "\(session):\(item.key)"
            if let t = tasks.firstIndex(where: { $0.agentKey == key }) {
                if item.completed, tasks[t].status != .done { tasks[t].status = .done }  // never move one the user placed
            } else if !item.completed, !item.title.isEmpty {
                tasks.append(TaskItem(title: item.title, status: .inbox, source: "From claude · \(session.prefix(8))",
                                      detail: item.detail, agentKey: key))
            }
        }
        if tasks != projects[i].tasks { projects[i].tasks = tasks }
    }
}
