import Foundation

struct AgentRun: Identifiable, Equatable {
    var id: String
    var name: String  // "Main session" or the meta description
    var type: String
    var model = ""
    var input = 0, output = 0, cacheRead = 0, cacheWrite = 0
    var started: Date?, ended: Date?
    var finished = false
    var brief = "", result = "", depth = 0
    var doing = ""  // the last tool call, e.g. "Edit Store.swift"
    var shown: Int { input + output + cacheWrite }
}

struct Run: Identifiable, Equatable {
    var id: String
    var title: String
    var file: String
    var modified: Date
    var main: AgentRun
    var agents: [AgentRun]
}

/// Reads Claude Code transcripts (~/.claude/projects). Blocking: call off the main actor.
enum RunsScan {
    /// `claude` is the project's command for Claude Code: another account keeps its transcripts in its own folder.
    static func list(dirs: [String], claude: String = ClaudeCommand.standard) -> [(id: String, file: String, modified: Date)] {
        let fm = FileManager.default, base = ClaudeCommand.configDir(claude) + "/projects"
        var out: [(id: String, file: String, modified: Date)] = []
        for d in Set(dirs.map { base + "/" + DiskScan.enc($0) }) {
            for f in (try? fm.contentsOfDirectory(atPath: d)) ?? [] where f.hasSuffix(".jsonl") {
                let p = d + "/" + f
                guard let m = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date else { continue }
                out.append((String(f.dropLast(6)), p, m))
            }
        }
        return Array(out.sorted { $0.modified > $1.modified }.prefix(30))  // ponytail: 30 newest sessions
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    /// One transcript file into an AgentRun plus the session title.
    private static func read(_ file: String, name: String, type: String, id: String, depth: Int) -> (AgentRun, String?) {
        var a = AgentRun(id: id, name: name, type: type, depth: depth)
        var title: String?
        var usage: [String: [Int]] = [:]
        var order = 0
        let text = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        text.enumerateLines { line, _ in
            guard line.contains("\"type\":\"assistant\"") || line.contains("\"type\":\"user\"") || line.contains("ai-title"),
                  let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return }
            let t = o["type"] as? String
            if t == "ai-title" { title = o["aiTitle"] as? String ?? title; return }
            let date = (o["timestamp"] as? String).flatMap { iso.date(from: $0) }
            if let date { if a.started == nil { a.started = date }; a.ended = date }
            let msg = o["message"] as? [String: Any]
            if t == "user" {
                if a.brief.isEmpty, let s = msg?["content"] as? String { a.brief = String(s.prefix(4000)) }
            } else if t == "assistant", let msg {
                if let m = msg["model"] as? String, m.hasPrefix("claude") { a.model = m }
                if let u = msg["usage"] as? [String: Any] {
                    order += 1
                    let key = msg["id"] as? String ?? "row\(order)"
                    usage[key] = ["input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"].map { u[$0] as? Int ?? 0 }
                }
                for b in msg["content"] as? [[String: Any]] ?? [] where b["type"] as? String == "tool_use" {
                    let i = b["input"] as? [String: Any] ?? [:]
                    let what = (i["file_path"] as? String).map { ($0 as NSString).lastPathComponent } ?? i["description"] as? String ?? i["pattern"] as? String ?? ""
                    a.doing = String(((b["name"] as? String ?? "") + " " + what).prefix(60))
                }
                for b in msg["content"] as? [[String: Any]] ?? [] where b["type"] as? String == "text" {
                    if let s = b["text"] as? String, !s.isEmpty { a.result = String(s.prefix(4000)) }
                }
            }
        }
        for u in usage.values { a.input += u[0]; a.output += u[1]; a.cacheRead += u[2]; a.cacheWrite += u[3] }
        return (a, title)
    }

    static func parse(file: String) -> Run {
        let fm = FileManager.default
        let modified = (try? fm.attributesOfItem(atPath: file))?[.modificationDate] as? Date ?? Date()
        let id = ((file as NSString).lastPathComponent as NSString).deletingPathExtension
        var (main, title) = read(file, name: "Main session", type: "", id: id, depth: 0)
        main.finished = Date().timeIntervalSince(modified) > 60
        let dir = (file as NSString).deletingPathExtension + "/subagents"
        var agents: [AgentRun] = []
        for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where f.hasPrefix("agent-") && f.hasSuffix(".jsonl") {
            let p = dir + "/" + f
            let aid = String(f.dropLast(6))
            let meta = (try? Data(contentsOf: URL(fileURLWithPath: dir + "/" + aid + ".meta.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            var (a, _) = read(p, name: meta["description"] as? String ?? aid, type: meta["agentType"] as? String ?? "", id: aid, depth: meta["spawnDepth"] as? Int ?? 1)
            let m = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date ?? Date()
            a.finished = meta["finished"] as? Bool ?? (Date().timeIntervalSince(m) > 60)
            agents.append(a)
        }
        agents.sort { ($0.started ?? .distantFuture) < ($1.started ?? .distantFuture) }
        let t = title ?? String(main.brief.prefix(80))
        return Run(id: id, title: t.isEmpty ? String(id.prefix(8)) : t, file: file, modified: modified, main: main, agents: agents)
    }

    /// "claude-sonnet-5-5" -> "Sonnet 5.5"
    static func modelName(_ id: String) -> String {
        let parts = id.split(separator: "-").map(String.init)
        guard parts.count >= 3, parts[0] == "claude" else { return id }
        let nums = parts.dropFirst(2).filter { Int($0) != nil && $0.count < 4 }
        return parts[1].capitalized + (nums.isEmpty ? "" : " " + nums.joined(separator: "."))
    }

    static func tokens(_ n: Int) -> String {
        if n < 1000 { return "\(n)" }
        if n < 1_000_000 { return "\(Int((Double(n) / 1000).rounded()))k" }
        return String(format: "%.1fM", (Double(n) / 100_000).rounded() / 10)
    }

    static func duration(_ s: TimeInterval) -> String {
        let n = Int(max(0, s))
        if n < 60 { return "\(n)s" }
        if n < 3600 { return "\(n / 60)m" }
        return "\(n / 3600)h \(n % 3600 / 60)m"
    }
}
