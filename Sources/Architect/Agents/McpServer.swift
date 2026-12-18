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
        - When you write a plan or find follow-up work, file every step or item with add_task, one call each, \
        with enough detail that a fresh session could do it. Do not file steps you are about to do yourself right now.
        - When you make a design or architecture choice the owner should confirm, record it with propose_decision.
        """

    static let tools: [[String: Any]] = [
        tool("add_task", "File a task on the project's board, in the \"From agents\" column, for the owner to pick up or send to an agent.",
             ["title": "Short imperative title.", "detail": "Everything a fresh session needs to do the task: context, files, acceptance."], required: ["title"]),
        tool("list_tasks", "List the tasks on the project's board with their ids and status.",
             ["status": "Only this column: inbox, ready, dev, review or done."], required: []),
        tool("update_task", "Move a task on the project's board to another column.",
             ["id": "Task id from list_tasks or add_task.", "status": "ready, dev, review or done."], required: ["id", "status"]),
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

    /// Sends one tool call to the app and waits for its answer.
    private static func forward(_ tool: String, _ args: [String: Any], client: String) -> (text: String, error: Bool) {
        let request: [String: Any] = ["architect_mcp": tool, "args": args, "client": client,
                                      "cwd": FileManager.default.currentDirectoryPath]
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
