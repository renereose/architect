import Foundation

/// What the other tabs show of a paired computer's project: it scans, and gives what this Mac's own scans would.
extension Far {
    private func rows(_ command: String, _ args: [String: Any]) -> [[String: Any]] { (try? call(command, args)) as? [[String: Any]] ?? [] }

    // MARK: Runtime

    /// Its containers and servers. Windows does not tell in which folder a server works, so there these are all of the
    /// computer's.
    func runtime(_ project: String) -> [RuntimeCard] {
        guard let r = (try? call("runtime", ["id": project])) as? [String: Any] else { return [] }
        let text = { (o: [String: Any], key: String) in o[key] as? String ?? "" }
        let containers = (r["containers"] as? [[String: Any]] ?? []).map { c in
            RuntimeCard(id: "d:" + text(c, "id"), origin: c["running"] as? Bool == true ? .docker : .stopped, name: text(c, "name"), command: text(c, "command"),
                        meta: text(c, "status"), ports: c["ports"] as? [Int] ?? [], pid: nil, container: text(c, "id"), session: nil)
        }
        let servers = (r["servers"] as? [[String: Any]] ?? []).map { s in
            RuntimeCard(id: "l:\(s["pid"] as? Int ?? 0)", origin: .local, name: text(s, "name"), command: text(s, "command"), meta: text(s, "meta"),
                        ports: s["ports"] as? [Int] ?? [], pid: Int32(s["pid"] as? Int ?? 0), container: nil, session: nil)
        }
        return containers + servers
    }

    func logs(_ project: String, _ container: String) -> String {
        do { return try call("runtime_logs", ["id": project, "container": container]) as? String ?? "" } catch { return error.localizedDescription }
    }

    // MARK: Skills & agents

    /// `all`: also those of its user, which "Send to dev with" offers.
    func claudeItems(_ project: String, all: Bool = false) -> [ClaudeItem] {
        var seen = Set<String>()
        let own = rows("claude_items", ["id": project]).filter { (all || $0["scope"] as? String == "project") && seen.insert($0["id"] as? String ?? "").inserted }
        return own.compactMap { i in
            guard let id = i["id"] as? String, let kind = (i["kind"] as? String).flatMap(ClaudeItem.Kind.init), let name = i["name"] as? String else { return nil }
            return ClaudeItem(id: id, kind: kind, name: name, description: i["description"] as? String ?? "", model: i["model"] as? String ?? "",
                              file: FarPath.here(i["file"] as? String ?? "", on: self.id),
                              uses: (i["uses"] as? [String] ?? []).filter(seen.contains), usedBy: (i["usedBy"] as? [String] ?? []).filter(seen.contains))
        }
    }

    // MARK: Agent runs

    /// Its Claude sessions, and one of them in full: `file`, or else the newest.
    func runs(_ project: String, file: String? = nil) -> (list: [RunsModel.Item], run: Run?) {
        let mine = "pc:\(id)/"
        var ask: [String: Any] = ["id": project]
        ask["session"] = file.map { String($0.dropFirst(mine.count)) }
        guard let r = (try? call("agent_runs", ask)) as? [String: Any] else { return ([], nil) }
        let list = (r["sessions"] as? [[String: Any]] ?? []).compactMap { s in
            (s["id"] as? String).map { RunsModel.Item(id: $0, file: mine + $0, modified: Date(timeIntervalSince1970: (s["modified"] as? Double ?? 0) / 1000)) }
        }
        guard let o = r["run"] as? [String: Any], let session = o["id"] as? String, let main = o["main"] as? [String: Any] else { return (list, nil) }
        let file = mine + session
        return (list, Run(id: session, title: o["title"] as? String ?? "", file: file, modified: list.first { $0.file == file }?.modified ?? .distantPast,
                          main: Self.agent(main, 0), agents: (o["agents"] as? [[String: Any]] ?? []).map { Self.agent($0, 1) }))
    }

    private static func agent(_ o: [String: Any], _ depth: Int) -> AgentRun {
        let text = { (key: String) in o[key] as? String ?? "" }, count = { (key: String) in o[key] as? Int ?? 0 }
        let date = { (key: String) in try? Date(text(key), strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
        return AgentRun(id: text("id"), name: text("name"), type: text("type"), model: text("model"), input: count("input"), output: count("output"),
                        cacheRead: count("cacheRead"), cacheWrite: count("cacheWrite"), started: date("started"), ended: date("ended"),
                        finished: o["finished"] as? Bool == true, brief: text("brief"), result: text("result"), depth: depth, doing: text("doing"))
    }

    // MARK: Disk

    /// Nil when it could not be measured.
    func disk(_ project: String) -> [DiskItem]? {
        guard let all = (try? call("storage_project", ["project": project], seconds: 600)) as? [[String: Any]] else { return nil }
        return all.compactMap { r in
            guard let row = r["id"] as? String, let name = r["name"] as? String, let bytes = r["bytes"] as? Int64 else { return nil }
            let kinds: [String: DiskItem.Kind] = ["git": .git, "build": .folder, "worktree": .worktree, "claude": name.contains("temp") ? .temp : .transcripts]
            return DiskItem(id: row, kind: kinds[r["section"] as? String ?? ""] ?? .other, name: name, detail: r["detail"] as? String ?? "", bytes: bytes,
                            path: (r["path"] as? String).map { FarPath.here($0, on: id) }, removal: r["removal"] as? String == "trash" ? .trash : .none)
        }
    }

    /// To its Recycle Bin. The path goes along: ids start again with its app, and one may name another row by now.
    func remove(_ item: DiskItem, at there: String) -> String? {
        failure { try call("storage_remove", ["id": item.id, "path": there], seconds: 600) }
    }
}
