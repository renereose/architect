import Foundation

/// `Architect --mcp`: a Model Context Protocol server over stdio that an agent (Claude Code, or any MCP
/// client) starts in a project folder. It holds no state: every tool call is forwarded to the running app
/// over the same socket the hooks use, and the app answers from `Store`.
enum McpServer {
    static let name = "architect"

    /// Keeps the board true to what agents are doing. Also told to every session that starts in a project, with the
    /// open tasks (see Store.sessionStart), so it does not hang on the agent reading these instructions.
    static let boardRule = """
        Before you plan or make the first change of any piece of work, call list_tasks. If a task covers the work, \
        call update_task with status "dev" first; if none does and the work is more than a trivial fix, add it with \
        add_task and move it to dev. Set it to "review" when the work is ready.
        """

    /// Shown to the agent by its client; this is what makes it use the tools without being asked. Every connected
    /// session pays for its length.
    static let instructions = """
        This project is tracked in Architect, its owner's project board. Use these tools without being asked:
        - \(boardRule)
        - Read a task with get_task before starting it. When you hand it to review, comment what was done and what was not.
        - When you write a plan or find follow-up work, file every step or item with add_task, one call each, \
        with enough detail that a fresh session could do it. Do not file steps you are about to do yourself right now.
        - When steps of a plan depend on each other, file the plan as cycles: add_cycle for each wave, in order, \
        then add_task with its cycle and blocked_by; a milestone (add_milestone) groups tasks across cycles.
        - When you make a design or architecture choice the owner should confirm, record it with propose_decision.
        """

    private static let id = "Task id, as ARC-12 from list_tasks or add_task."
    private static let fields: [String: String] = [
        "priority": "none, low, medium, high or urgent.",
        "labels": "Comma-separated; replaces the labels.",
        "estimate": "Points: 1, 2, 3, 5, 8 or none.",
        "parent": "Id of the task this is a sub-task of, or none.",
        "blocked_by": "Comma-separated ids of tasks that must be done first, or none.",
        "assignee": "owner, claude, a /command, an agent name, or none.",
        "cycle": "Name of a cycle from add_cycle, or none.",
        "milestone": "Name of a milestone from add_milestone, or none.",
    ]

    static let tools: [[String: Any]] = [
        tool("add_task", "File a task on the project's board, in the \"From agents\" column, for the owner to pick up or send to an agent.",
             fields.merging(["title": "Short imperative title.", "detail": "Everything a fresh session needs to do the task: context, files, acceptance."]) { $1 },
             required: ["title"]),
        tool("list_tasks", "List the tasks on the project's board: id [status priority blocked cycle] title.",
             ["status": "Only this column: \(TaskStatus.allCases.map(\.rawValue).joined(separator: ", "))."], required: []),
        tool("get_task", "One task in full: fields, relations, sub-tasks, description, recent activity.", ["id": id], required: ["id"]),
        tool("update_task", "Change a task: its column and any field, with an optional comment.",
             fields.merging(["id": id, "status": "backlog, ready, dev, review, done or canceled.", "comment": "Left on the task, e.g. what was done."]) { $1 },
             required: ["id"]),
        tool("comment_task", "Leave a comment on a task.", ["id": id, "text": "The comment."], required: ["id", "text"]),
        tool("add_cycle", "Add a cycle: a wave (ordered group that ends when its tasks are closed), or a sprint when given both dates.",
             ["name": "Short name, e.g. Wave 1.", "goal": "What the cycle is for.", "start": "YYYY-MM-DD, with end.", "end": "YYYY-MM-DD, with start."],
             required: ["name"]),
        tool("add_milestone", "Add a milestone: a named goal that tasks of any cycle work towards.",
             ["name": "Short name.", "description": "What reaching it means.", "target": "YYYY-MM-DD."], required: ["name"]),
        tool("propose_decision", "Record a design or architecture decision for the owner to accept or reject.",
             ["title": "The decision, as one statement.", "rationale": "Why, and what was ruled out."], required: ["title", "rationale"]),
    ]

    private static func tool(_ name: String, _ description: String, _ properties: [String: String], required: [String]) -> [String: Any] {
        ["name": name, "description": description,
         "inputSchema": ["type": "object", "properties": properties.mapValues { ["type": "string", "description": $0] }, "required": required]]
    }

    static func run() -> Never {
        var client = "an agent"
        while let line = readLine() {
            guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
            if let name = ((message["params"] as? [String: Any])?["clientInfo"] as? [String: Any])?["name"] as? String { client = name }
            let from = client
            guard let reply = respond(to: message, call: { forward($0, $1, client: from) }),
                  let data = try? JSONSerialization.data(withJSONObject: reply) else { continue }
            FileHandle.standardOutput.write(data + Data([10]))  // one message per line
        }
        exit(0)
    }

    /// The JSON-RPC reply to one message, or nil for a notification. `call` runs a tool.
    static func respond(to message: [String: Any], call: (String, [String: Any]) -> (text: String, error: Bool)) -> [String: Any]? {
        guard let id = message["id"], let method = message["method"] as? String else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        var reply: [String: Any] = ["jsonrpc": "2.0", "id": id]
        switch method {
        case "initialize":
            reply["result"] = ["protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                               "capabilities": ["tools": [String: Any]()],
                               "serverInfo": ["name": name, "version": "0.1"],
                               "instructions": instructions] as [String: Any]
        case "ping":
            reply["result"] = [String: Any]()
        case "tools/list":
            reply["result"] = ["tools": tools]
        case "tools/call":
            let r = call(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:])
            reply["result"] = ["content": [["type": "text", "text": r.text]], "isError": r.error] as [String: Any]
        default:
            reply["error"] = ["code": -32601, "message": "Method not found: \(method)"] as [String: Any]
        }
        return reply
    }

    /// This process's ancestors: the agent that started it, the shell that started the agent, and so on.
    private static let ancestors: [pid_t] = {
        var out: [pid_t] = [], pid = getppid()
        while pid > 1, out.count < 20 {
            out.append(pid)
            var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { break }
            pid = info.kp_eproc.e_ppid
        }
        return out
    }()

    /// The Architect terminal the calling agent runs in, with its topic: the daemon's session whose shell is one of
    /// this process's ancestors. An agent's MCP servers need not get its environment, so ARCHITECT_TERMINAL_ID may
    /// be missing here. Asked on each call, as the topic changes.
    private static func terminalSession() -> (id: String, topic: String)? {
        guard let s = DaemonClient.list()?.first(where: { ancestors.contains(pid_t($0.pid)) }) else { return nil }
        return (s.id, s.topic ?? "")
    }

    /// Sends one tool call to the app and waits for its answer.
    private static func forward(_ tool: String, _ args: [String: Any], client: String) -> (text: String, error: Bool) {
        var request: [String: Any] = ["architect_mcp": tool, "args": args, "client": client,
                                      "cwd": FileManager.default.currentDirectoryPath]
        if let session = terminalSession() { request["terminal"] = session.id; request["topic"] = session.topic }
        guard let fd = DaemonClient.connect(path: HookServer.socketPath) else {
            return ("Architect is not running, so nothing was recorded. Ask the owner to open it.", true)
        }
        defer { close(fd) }
        guard let body = try? JSONSerialization.data(withJSONObject: request), Daemon.writeAll(fd, [UInt8](body)) else {
            return ("Could not reach Architect.", true)
        }
        var out = Data(), buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &buf, buf.count)
            if n > 0 { out.append(contentsOf: buf[0..<n]) } else if n < 0 && errno == EINTR { continue } else { break }
        }
        guard let answer = (try? JSONSerialization.jsonObject(with: out)) as? [String: Any], let text = answer["text"] as? String else {
            return ("Architect did not answer.", true)
        }
        return (text, answer["error"] as? Bool ?? false)
    }
}
