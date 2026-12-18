import Foundation

/// Terminal work status from Claude Code hooks, and the board a starting session is handed.
extension Check {
    static func workStatus(_ home: String) -> String? {
        if let problem = MainActor.assumeIsolated({ statusMachine() }) { return problem }
        if let problem = MainActor.assumeIsolated({ sessionStartAnswer(home) }) { return problem }
        if let problem = hookCommands(home) { return problem }
        if let problem = upgrade(home) { return problem }
        return terminalID(home)
    }

    private static func event(_ name: String, _ id: String?, _ extra: [String: Any] = [:]) -> [String: Any] {
        var p: [String: Any] = ["hook_event_name": name, "session_id": "s", "cwd": "/x"]
        if let id { p["architect_terminal"] = id }
        return p.merging(extra) { $1 }
    }

    /// Prompt, question, answer, stop, looked at; events without an id; two terminals in one folder; the roll-up.
    @MainActor private static func statusMachine() -> String? {
        let t = Terminals(), a = "A", b = "B"
        var step = 0
        func expect(_ e: [String: Any]?, _ want: WorkMark?, _ id: String = a) -> Bool {
            step += 1
            if let e { t.hook(e) }
            return t.mark(id) == want
        }
        guard expect(event("SessionStart", a, ["source": "startup"]), .idle), expect(event("UserPromptSubmit", a), .working),
              expect(event("Notification", a, ["notification_type": "permission_prompt"]), .needsInput),
              expect(event("PostToolUse", a), .working), expect(event("Notification", a), .needsInput),
              expect({ t.typed(a); return nil }(), .working), expect(event("SessionStart", a, ["source": "compact"]), .working),
              expect(event("Stop", a), .done), expect(event("SubagentStop", a), .done), expect({ t.seen(a); return nil }(), .idle),
              expect(event("UserPromptSubmit", a), .working), expect(event("Interrupt", a, ["reason": "stop"]), .done),
              expect(event("UserPromptSubmit", a), .working), expect(event("StopFailure", a), .done)
        else { return "status sequence broke at step \(step): \(String(describing: t.mark(a)))" }
        let before = t.work
        t.hook(event("UserPromptSubmit", nil)); t.hook(event("Notification", ""))
        guard t.work == before, t.mark(b) == nil else { return "an event without a terminal id changed a status" }
        t.hook(event("Notification", b))
        guard t.mark(b) == .needsInput, t.mark(a) == .done else { return "an event landed on the neighbour in the same folder" }
        t.typed(a)
        guard t.mark(a) == .done else { return "typing into a finished terminal changed it" }
        guard let r = WorkMark.rollUp([.working, .needsInput, .done, .idle, .needsInput]), r.mark == .needsInput, r.needsInput == 2,
              WorkMark.rollUp([.working, .idle])?.mark == .working, WorkMark.rollUp([.working, .done, .exited])?.mark == .done,
              WorkMark.rollUp([.idle, .exited])?.needsInput == 0, WorkMark.rollUp([]) == nil else { return "roll-up" }
        return nil
    }

    /// Open tasks, work in progress first, at most 20; done ones left out; the rule; nothing outside a project.
    @MainActor private static func sessionStartAnswer(_ home: String) -> String? {
        let store = Store(), dir = home + "/board"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        store.projects = [Project(name: "b", path: dir)]
        func answer(_ cwd: String = dir) -> String? {
            store.sessionStart(["hook_event_name": "SessionStart", "cwd": cwd, "source": "startup"]).map { String(decoding: $0, as: UTF8.self) }
        }
        guard let empty = answer(), empty.contains("No open tasks"), empty.contains(McpServer.boardRule) else { return "empty board" }
        // filed through the agents' own tool, so this does not depend on how a task is built
        func add(_ title: String, _ status: String? = nil) {
            _ = store.mcp(["architect_mcp": "add_task", "cwd": dir, "args": ["title": title]])
            if let status, let t = store.projects[0].tasks.last {
                _ = store.mcp(["architect_mcp": "update_task", "cwd": dir, "args": ["id": String(t.id.uuidString.prefix(8)), "status": status]])
            }
        }
        add("Inbox one"); add("Shipped", "done"); add("Being built", "dev"); add("Up next", "ready")
        guard let text = answer(), !text.contains("Shipped"), let dev = text.range(of: "[dev] Being built"),
              let ready = text.range(of: "[ready] Up next"), let inbox = text.range(of: "[inbox] Inbox one"),
              dev.lowerBound < ready.lowerBound, ready.lowerBound < inbox.lowerBound, text.hasSuffix(McpServer.boardRule + "\n")
        else { return "open tasks, in order, without the done one: \(answer() ?? "nil")" }
        for i in 0..<20 { add("Extra \(i)") }
        guard let long = answer(), long.contains("[dev] Being built"), long.contains("and 3 more"),
              long.components(separatedBy: "\n").filter({ $0.range(of: #"^[A-Z]+-[0-9]+ \["#, options: .regularExpression) != nil }).count == 20 else { return "not cut at 20" }
        return answer(home) == nil ? nil : "a folder outside every project got an answer"
    }

    /// Runs a hook command as Claude Code does: payload on stdin, under `sh`.
    private static func run(_ command: String, _ input: String, env: [String: String]) -> (ok: Bool, out: String) {
        let p = Process(), inp = Pipe(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", command]
        p.standardInput = inp; p.standardOutput = out; p.standardError = out
        var e = ProcessInfo.processInfo.environment
        e["ARCHITECT_TERMINAL_ID"] = nil
        p.environment = e.merging(env) { $1 }
        guard (try? p.run()) != nil else { return (false, "") }
        try? inp.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try? inp.fileHandleForWriting.close()
        let printed = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(decoding: printed, as: UTF8.self))
    }

    /// Every installed command: silent and exit 0 without the app; with it, the id comes along and only
    /// SessionStart prints (the app's answer).
    private static func hookCommands(_ home: String) -> String? {
        let sock = home + "/ws.sock", url = URL(fileURLWithPath: home + "/ws-settings.json")
        HookInstaller.install(settingsAt: url, command: HookInstaller.command(socket: sock))
        guard let root = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else { return "nothing installed" }
        var commands = [String: String]()
        for e in HookInstaller.events {
            guard let c = (((hooks[e.name] as? [[String: Any]])?.first?["hooks"]) as? [[String: Any]])?.first?["command"] as? String
            else { return "no command for \(e.name)" }
            commands[e.name] = c
        }
        let ours = ["TERM_PROGRAM": "Architect", "ARCHITECT_TERMINAL_ID": "T-1"]
        for (name, c) in commands {
            let r = run(c, #"{"hook_event_name":"\#(name)","cwd":"/x"}"#, env: ours)
            if !r.ok || !r.out.isEmpty { return "\(name) without the app: exit ok \(r.ok), printed \(r.out)" }
        }
        let got = Received(), arrived = DispatchSemaphore(value: 0)
        let server = HookServer(path: sock) { p in
            got.add(p); arrived.signal()
            return p["hook_event_name"] as? String == "SessionStart" ? Data("board here\n".utf8) : nil
        }
        guard server.start() else { return "server did not start" }
        defer { server.stop() }
        for (name, c) in commands {
            let r = run(c, #"{"hook_event_name":"\#(name)","cwd":"/x","session_id":"s"}"#, env: ours)
            guard arrived.wait(timeout: .now() + 2) == .success, let p = got.last() else { return "\(name) did not arrive" }
            guard p["hook_event_name"] as? String == name, p["architect_terminal"] as? String == "T-1", p["session_id"] as? String == "s"
            else { return "\(name) arrived as \(p)" }
            guard r.ok, r.out == (name == "SessionStart" ? "board here\n" : "") else { return "\(name) printed \(r.out.debugDescription)" }
        }
        // outside our terminals: no id, and only the events every Claude sends
        let plain = run(commands["SessionStart"]!, #"{"hook_event_name":"SessionStart","cwd":"/x"}"#, env: ["TERM_PROGRAM": "other"])
        guard plain.ok, arrived.wait(timeout: .now() + 2) == .success, got.last()?["architect_terminal"] as? String == "" else { return "no id outside" }
        _ = run(commands["UserPromptSubmit"]!, #"{"hook_event_name":"UserPromptSubmit","cwd":"/x"}"#, env: ["TERM_PROGRAM": "other"])
        return arrived.wait(timeout: .now() + 0.5) == .success ? "a status event was sent from outside our terminals" : nil
    }

    /// A project connected by the previous version gets the new hooks on the next launch, and loses them all again.
    private static func upgrade(_ home: String) -> String? {
        let url = URL(fileURLWithPath: home + "/old-settings.json"), sock = home + "/hooks.sock"
        let mine = #"{"model":"x","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo mine"}]}]}}"#
        let old = "/usr/bin/nc -U -w 2 '\(sock)' >/dev/null 2>&1 || true", oldOurs = HookInstaller.onlyOurs + old
        func group(_ c: String, _ m: String? = nil) -> [String: Any] { ["hooks": [["type": "command", "command": c]]].merging(m.map { ["matcher": $0] } ?? [:]) { $1 } }
        var root = (try? JSONSerialization.jsonObject(with: Data(mine.utf8))) as? [String: Any] ?? [:]
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        hooks["Stop"] = (hooks["Stop"] as? [[String: Any]] ?? []) + [group(oldOurs)]
        hooks["Notification"] = [group(oldOurs, "permission_prompt|elicitation_dialog|agent_needs_input")]
        hooks["PostToolUse"] = [group(old, "TodoWrite|TaskCreate|TaskUpdate|ExitPlanMode")]
        hooks["SubagentStop"] = [group(old)]; hooks["SessionStart"] = [group(old)]
        root["hooks"] = hooks
        root["permissions"] = ["allow": [HookInstaller.mcpPermission]]
        try? JSONSerialization.data(withJSONObject: root).write(to: url)
        let new = HookInstaller.command(socket: sock)
        HookInstaller.install(settingsAt: url, command: new)
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        guard !text.contains(">/dev/null 2>&1 || true"), text.contains("echo mine"),
              let after = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])?["hooks"] as? [String: Any] else { return "old hooks left" }
        for e in HookInstaller.events {
            let commands = (after[e.name] as? [[String: Any]] ?? []).flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.compactMap { $0["command"] as? String }
            guard commands.filter({ $0.contains(HookInstaller.marker) }) == [(e.ours ? HookInstaller.onlyOurs : "") + new] else { return "\(e.name): \(commands)" }
        }
        HookInstaller.uninstall(settingsAt: url)
        let back = try? JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary
        return back == (try? JSONSerialization.jsonObject(with: Data(mine.utf8))) as? NSDictionary ? nil : "uninstall did not restore the owner's file"
    }

    /// The daemon puts a terminal's id in its environment, and a hook run inside it sends that id.
    private static func terminalID(_ home: String) -> String? {
        let id = UUID().uuidString, sock = home + "/e2e.sock", url = URL(fileURLWithPath: home + "/e2e-settings.json")
        HookInstaller.install(settingsAt: url, command: HookInstaller.command(socket: sock))
        guard let root = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any],
              let stop = ((((root["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])?.first?["hooks"]) as? [[String: Any]])?.first?["command"] as? String
        else { return "no Stop command" }
        try? stop.write(toFile: home + "/e2e.sh", atomically: true, encoding: .utf8)
        try? #"{"hook_event_name":"Stop","cwd":"/x"}"#.write(toFile: home + "/e2e.json", atomically: true, encoding: .utf8)
        let got = Received(), arrived = DispatchSemaphore(value: 0)
        let server = HookServer(path: sock) { got.add($0); arrived.signal(); return nil }
        guard server.start() else { return "server did not start" }
        defer { server.stop() }
        guard let conn = Attached(id: id, project: "check", cwd: "/tmp", cols: 80, rows: 24, onData: { _ in }, onClose: {}) else { return "attach failed" }
        defer { conn.close(); DaemonClient.kill(id) }
        conn.send(Array("sh \(home)/e2e.sh < \(home)/e2e.json\n".utf8)[...])
        guard arrived.wait(timeout: .now() + 5) == .success else { return "the hook in a terminal sent nothing" }
        return got.last()?["architect_terminal"] as? String == id ? nil : "arrived with id \(got.last()?["architect_terminal"] ?? "none")"
    }
}

private final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [[String: Any]] = []
    func add(_ p: [String: Any]) { lock.lock(); all.append(p); lock.unlock() }
    func last() -> [String: Any]? { lock.lock(); defer { lock.unlock() }; return all.last }
}
