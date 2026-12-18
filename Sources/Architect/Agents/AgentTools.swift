import Foundation

extension Store {
    /// One tool call from the MCP bridge (see McpServer): {"architect_mcp": tool, "cwd", "client", "args"}, and
    /// "terminal" and "topic" when the agent runs in one of Architect's terminals. Answers {"text": …, "error": Bool}
    /// as JSON. Answers are short: agents pay for every word.
    func mcp(_ p: [String: Any]) -> Data {
        func reply(_ text: String, error: Bool = false) -> Data {
            (try? JSONSerialization.data(withJSONObject: ["text": text, "error": error])) ?? Data()
        }
        guard let tool = p["architect_mcp"] as? String, let cwd = p["cwd"] as? String, let i = project(forCwd: cwd) else {
            return reply("This folder is not a project in Architect, so nothing was recorded.", error: true)
        }
        let client = p["client"] as? String ?? "an agent"
        let terminal = (p["terminal"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let who = (p["topic"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? client
        let edit = TaskEdit(args: p["args"] as? [String: Any] ?? [:], project: projects[i])
        let answer: (String, Bool) = acting(as: who) {
            switch tool {
            case "add_task": return addTask(edit, in: i, source: "From \(client)")
            case "list_tasks": return listTasks(edit, in: i)
            case "get_task": return getTask(edit, in: i)
            case "update_task": return updateTask(edit, in: i, session: terminal.map { TaskSession(id: $0, name: who) })
            case "comment_task": return commentTask(edit, in: i, who: who)
            case "add_cycle": return addCycle(edit, in: i)
            case "add_milestone": return addMilestone(edit, in: i)
            case "propose_decision":
                let title = edit.text("title")
                guard !title.isEmpty else { return ("A decision needs a title.", true) }
                if let same = projects[i].decisions.first(where: { $0.title == title }) {
                    return ("Already recorded as \(same.status.rawValue); nothing added.", false)
                }
                projects[i].decisions.append(Decision(title: String(title.prefix(300)), rationale: edit.text("rationale"), status: .proposed, source: "From \(client)"))
                return ("Recorded as proposed. The owner accepts or rejects it in Architect.", false)
            default: return ("Unknown tool \(tool).", true)
            }
        }
        return reply(answer.0, error: answer.1)
    }

    private func addTask(_ edit: TaskEdit, in i: Int, source: String) -> (String, Bool) {
        let title = edit.text("title")
        guard !title.isEmpty else { return ("A task needs a title.", true) }
        if let same = projects[i].tasks.first(where: { $0.title == title && !$0.status.isClosed }) {
            return ("Already on the board as \(projects[i].ref(same)) (\(same.status.rawValue)); nothing added.", false)
        }
        let task = TaskItem(title: String(title.prefix(300)), status: .inbox, source: source, detail: edit.text("detail").isEmpty ? nil : edit.text("detail"))
        var tasks = projects[i].tasks + [task]
        if let problem = edit.apply(to: task.id, in: &tasks) { return (problem, true) }
        projects[i].tasks = tasks
        return ("Filed as \(projects[i].ref(projects[i].tasks.last!)) in From agents.", false)
    }

    private func addCycle(_ edit: TaskEdit, in i: Int) -> (String, Bool) {
        let name = edit.text("name")
        guard !name.isEmpty else { return ("A cycle needs a name.", true) }
        if projects[i].cycle(named: name) != nil { return ("Cycle \(name) exists; nothing added.", false) }
        let start = TaskEdit.date(edit.text("start")), end = TaskEdit.date(edit.text("end"))
        guard (edit.text("start").isEmpty && edit.text("end").isEmpty) || (start != nil && end != nil && start! <= end!) else {
            return ("Give start and end as YYYY-MM-DD with start not after end, or neither.", true)
        }
        let goal = edit.text("goal")
        projects[i].cycles = projects[i].cycleList + [Cycle(name: String(name.prefix(100)), goal: goal.isEmpty ? nil : goal, start: start, end: end)]
        return ("Added cycle \(name) as number \(projects[i].cycleList.count). Give tasks to it with add_task's cycle.", false)
    }

    private func addMilestone(_ edit: TaskEdit, in i: Int) -> (String, Bool) {
        let name = edit.text("name")
        guard !name.isEmpty else { return ("A milestone needs a name.", true) }
        if projects[i].milestone(named: name) != nil { return ("Milestone \(name) exists; nothing added.", false) }
        let target = TaskEdit.date(edit.text("target"))
        guard edit.text("target").isEmpty || target != nil else { return ("Give target as YYYY-MM-DD.", true) }
        let detail = edit.text("description")
        projects[i].milestones = (projects[i].milestones ?? []) + [Milestone(name: String(name.prefix(100)), detail: detail.isEmpty ? nil : detail, target: target)]
        return ("Added milestone \(name).", false)
    }

    private func listTasks(_ edit: TaskEdit, in i: Int) -> (String, Bool) {
        let filter = edit.text("status")
        guard filter.isEmpty || TaskStatus(rawValue: filter) != nil else {
            return ("Unknown status \"\(filter)\". Use \(TaskEdit.statuses).", true)
        }
        let lines = projects[i].tasks.filter { filter.isEmpty || $0.status.rawValue == filter }.map(projects[i].agentLine)
        return (lines.isEmpty ? "No tasks." : lines.joined(separator: "\n"), false)
    }

    private func getTask(_ edit: TaskEdit, in i: Int) -> (String, Bool) {
        let p = projects[i]
        switch edit.find("id") {
        case .failure(let problem): return (problem.text, true)
        case .success(let t): return (p.agentDetail(p.tasks[t]), false)
        }
    }

    private func updateTask(_ edit: TaskEdit, in i: Int, session: TaskSession?) -> (String, Bool) {
        let t: Int
        switch edit.find("id") {
        case .failure(let problem): return (problem.text, true)
        case .success(let found): t = found
        }
        var tasks = projects[i].tasks
        let id = tasks[t].id
        var status: TaskStatus?
        if !edit.text("status").isEmpty {
            guard let s = TaskStatus(rawValue: edit.text("status")), s != .inbox else { return ("Status must be \(TaskEdit.statuses.replacingOccurrences(of: "inbox, ", with: "")).", true) }
            status = s
        }
        if let problem = edit.apply(to: id, in: &tasks) { return (problem, true) }
        let comment = edit.text("comment")
        guard status != nil || !comment.isEmpty || edit.hasFields else { return ("Nothing to change: give status, a field or a comment.", true) }
        if let status {
            tasks.set(id) {
                $0.status = status
                if status == .dev { $0.session = session ?? $0.session } else if $0.session != nil { $0.session = nil }
            }
        }
        if !comment.isEmpty { tasks.set(id) { $0.activity.append(TaskActivity(date: Date(), who: actor, what: "commented", comment: String(comment.prefix(4000)))) } }
        projects[i].tasks = tasks
        let after = projects[i].tasks.task(id)!
        var text = "\(projects[i].ref(after)) is now in \(after.status.title)."
        if status == .dev, projects[i].tasks.isBlocked(id) {
            text += " Note: blocked by \(projects[i].tasks.openBlockers(of: id).map(projects[i].ref).joined(separator: ", "))."
        }
        return (text, false)
    }

    private func commentTask(_ edit: TaskEdit, in i: Int, who: String) -> (String, Bool) {
        let text = edit.text("text")
        guard !text.isEmpty else { return ("A comment needs text.", true) }
        switch edit.find("id") {
        case .failure(let problem): return (problem.text, true)
        case .success(let t):
            projects[i].tasks[t].activity.append(TaskActivity(date: Date(), who: who, what: "commented", comment: String(text.prefix(4000))))
            return ("Commented on \(projects[i].ref(projects[i].tasks[t])).", false)
        }
    }

    /// What a Claude session that starts in a project is told, as its SessionStart hook prints it into its context:
    /// the open tasks, at most 20 with work in progress first, and the board rule. Nil outside every project.
    func sessionStart(_ p: [String: Any]) -> Data? {
        guard let cwd = p["cwd"] as? String, let i = project(forCwd: cwd) else { return nil }
        let order: [TaskStatus] = [.dev, .ready, .review, .inbox, .backlog]
        func rank(_ t: TaskItem) -> Int { order.firstIndex(of: t.status) ?? order.count }
        let open = projects[i].tasks.enumerated().filter { !$0.element.status.isClosed }
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        var text = open.isEmpty ? "No open tasks on this project's Architect board."
            : "Open tasks on this project's Architect board (id [column] title):\n" + open.prefix(20).map(projects[i].agentLine).joined(separator: "\n")
        if open.count > 20 { text += "\n… and \(open.count - 20) more: list_tasks shows them all." }
        return Data((text + "\n" + McpServer.boardRule + "\n").utf8)
    }
}

extension Project {
    /// A task as agents see it: id, column with priority and a blocked mark, title.
    func agentLine(_ t: TaskItem) -> String {
        let marks = [t.status.rawValue, t.priority == .none ? nil : t.priority.rawValue, tasks.isBlocked(t.id) ? "blocked" : nil,
                     cycle(t.cycle).map { "cycle " + $0.name }].compactMap { $0 }
        return "\(ref(t)) [\(marks.joined(separator: " "))] \(t.title)"
    }

    /// Everything about one task, for get_task: fields, links, sub-tasks, description, the last few activity lines.
    func agentDetail(_ t: TaskItem) -> String {
        var head = [t.status.rawValue]
        if t.priority != .none { head.append(t.priority.rawValue) }
        if let e = t.estimate { head.append("\(e)pt") }
        if let d = t.dueDate { head.append("due " + d.formatted(.iso8601.year().month().day())) }
        if t.assignee != nil { head.append("assignee " + (t.assignee == TaskItem.me ? "owner" : TaskItem.assigneeTitle(t.assignee))) }
        var out = ["\(ref(t)) [\(head.joined(separator: ", "))] \(t.title)"]
        if let c = cycle(t.cycle) { out.append("Cycle: " + c.name) }
        if let m = milestone(t.milestone) { out.append("Milestone: " + m.name) }
        if !t.labels.isEmpty { out.append("Labels: " + t.labels.joined(separator: ", ")) }
        if let p = t.parent, let parent = tasks.task(p) { out.append("Parent: " + agentLine(parent)) }
        for link in tasks.links(of: t.id) { out.append("\(link.kind.title): " + agentLine(link.task)) }
        let subs = tasks.subtasks(of: t.id)
        if let progress = tasks.progress(of: t.id) {
            out.append("Sub-tasks \(progress.done)/\(progress.total):")
            out += subs.map { "  " + agentLine($0) }
        }
        if let d = t.detail { out.append("\n" + d) }
        let recent = t.activity.suffix(5)
        if !recent.isEmpty {
            out.append("\nActivity:")
            out += recent.map { a in "- \(a.date.formatted(.iso8601.year().month().day())) \(a.who): \(a.comment.map { "\u{201C}\($0)\u{201D}" } ?? a.what)" }
        }
        return out.joined(separator: "\n")
    }
}

/// The optional fields of add_task and update_task, read and checked before anything changes.
struct TaskEdit {
    let args: [String: Any]
    let project: Project
    static let fields = ["priority", "labels", "estimate", "parent", "blocked_by", "assignee", "cycle", "milestone"]

    /// "YYYY-MM-DD" as the start of that day, nil for anything else.
    static func date(_ text: String) -> Date? {
        let f = DateFormatter()
        f.calendar = .current; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: text)
    }
    /// Whether any of `fields` was given.
    var hasFields: Bool { Self.fields.contains { args[$0] != nil } }

    static let statuses = TaskStatus.allCases.map(\.rawValue).joined(separator: ", ")

    init(args: [String: Any], project: Project) { self.args = args; self.project = project }

    /// A string argument, trimmed; numbers are taken as their text.
    func text(_ key: String) -> String {
        let v = args[key]
        let s = v as? String ?? (v as? NSNumber).map { $0.stringValue } ?? ""
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    struct Problem: Error { let text: String }

    func find(_ key: String, in tasks: [TaskItem]? = nil) -> Result<Int, Problem> { find(id: text(key), in: tasks) }

    func find(id: String, in tasks: [TaskItem]? = nil) -> Result<Int, Problem> {
        let id = id.trimmingCharacters(in: .whitespaces)
        var p = project
        if let tasks { p.tasks = tasks }
        switch p.lookup(id) {
        case .found(let i): return .success(i)
        case .ambiguous: return .failure(Problem(text: "Id \(id) matches several tasks; use its \(p.taskKey)- id."))
        case .missing: return .failure(Problem(text: id.isEmpty ? "Give a task id." : "No task \(id). Call list_tasks for the ids."))
        }
    }

    /// Sets priority, labels, estimate, parent, blocked_by, assignee, cycle and milestone where given. Returns the first problem and
    /// leaves `tasks` as it was then.
    func apply(to id: UUID, in tasks: inout [TaskItem]) -> String? {
        var t = tasks
        if !text("priority").isEmpty {
            guard let p = TaskPriority(rawValue: text("priority").lowercased()) else { return "Priority must be none, low, medium, high or urgent." }
            t.set(id) { $0.priority = p }
        }
        if args["labels"] != nil { t.set(id) { $0.labels = TaskText.labels(text("labels")) } }
        if !text("estimate").isEmpty {
            let e = text("estimate").lowercased()
            guard e == "none" || Int(e).map(TaskItem.estimates.contains) == true else { return "Estimate must be 1, 2, 3, 5, 8 or none." }
            t.set(id) { $0.estimate = Int(e) }
        }
        if !text("parent").isEmpty {
            if text("parent").lowercased() == "none" { t.set(id) { $0.parent = nil } } else {
                switch find("parent", in: t) {
                case .failure(let e): return e.text
                case .success(let p):
                    let parent = t[p]
                    guard t.canSetParent(parent.id, of: id) else { return "\(project.ref(parent)) cannot be its parent: that would make a loop." }
                    t.set(id) { $0.parent = parent.id }
                }
            }
        }
        if !text("blocked_by").isEmpty {
            if text("blocked_by").lowercased() == "none" {
                for b in t.blockers(of: id) { t.unrelate(id, b.id) }
            } else {
                for ref in text("blocked_by").split(separator: ",") {
                    switch find(id: String(ref), in: t) {
                    case .failure(let e): return e.text
                    case .success(let b):
                        let blocker = t[b].id
                        guard t.relate(id, .blockedBy, blocker) else { return "A task cannot block itself." }
                    }
                }
            }
        }
        if !text("assignee").isEmpty {
            let a = text("assignee")
            switch a.lowercased() {
            case "none": t.set(id) { $0.assignee = nil }
            case "owner", "me": t.set(id) { $0.assignee = TaskItem.me }
            case "claude": t.set(id) { $0.assignee = "" }
            default:
                guard let name = SendWith.clean(a), !name.isEmpty else { return "Assignee must be owner, claude, a /command, an agent name or none." }
                t.set(id) { $0.assignee = name }
            }
        }
        if !text("cycle").isEmpty {
            if text("cycle").lowercased() == "none" { t.set(id) { $0.cycle = nil } } else {
                guard let c = project.cycle(named: text("cycle")) else { return "No cycle \(text("cycle")). add_cycle creates it." }
                t.set(id) { $0.cycle = c.id }
            }
        }
        if !text("milestone").isEmpty {
            if text("milestone").lowercased() == "none" { t.set(id) { $0.milestone = nil } } else {
                guard let m = project.milestone(named: text("milestone")) else { return "No milestone \(text("milestone")). add_milestone creates it." }
                t.set(id) { $0.milestone = m.id }
            }
        }
        tasks = t
        return nil
    }
}
