import Foundation

struct RuntimeCard: Identifiable, Equatable {
    enum Origin: String { case docker = "Docker", terminal = "Terminal", local = "Local", stopped = "Stopped" }
    var id: String
    var origin: Origin
    var name: String
    var command: String
    var meta: String
    var ports: [Int]
    var pid: Int32?
    var container: String?
    var session: String?
}

/// Blocking: what runs for a project. Pure parsers plus one snapshot function; call off the main actor.
enum RuntimeScan {
    typealias Proc = (pid: Int32, ppid: Int32, args: String)

    static func parsePs(_ out: String) -> [Proc] {
        out.split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard f.count >= 2, let p = Int32(f[0]), let pp = Int32(f[1]) else { return nil }
            return (p, pp, f.count > 2 ? f[2].trimmingCharacters(in: .whitespaces) : "")
        }
    }

    /// pid -> sorted unique ports from `lsof -Fpn`.
    static func parseListen(_ out: String) -> [Int32: [Int]] {
        var r: [Int32: Set<Int>] = [:], cur: Int32?
        for l in out.split(separator: "\n") {
            if l.hasPrefix("p") { cur = Int32(l.dropFirst()) }
            else if l.hasPrefix("n"), let c = cur, let port = l.split(separator: ":").last.flatMap({ Int($0) }) { r[c, default: []].insert(port) }
        }
        return r.mapValues { $0.sorted() }
    }

    static func parseCwd(_ out: String) -> [Int32: String] {
        var r: [Int32: String] = [:], cur: Int32?
        for l in out.split(separator: "\n") {
            if l.hasPrefix("p") { cur = Int32(l.dropFirst()) }
            else if l.hasPrefix("n"), let c = cur { r[c] = String(l.dropFirst()) }
        }
        return r
    }

    /// Published host ports of "127.0.0.1:1025->1025/tcp, 6379/tcp", unique and sorted.
    static func hostPorts(_ s: String) -> [Int] {
        var set = Set<Int>()
        for part in s.components(separatedBy: ", ") {
            guard let arrow = part.range(of: "->") else { continue }
            if let p = part[..<arrow.lowerBound].split(separator: ":").last.flatMap({ Int($0) }) { set.insert(p) }
        }
        return set.sorted()
    }

    static func descendants(of pid: Int32, in table: [Proc]) -> [Int32] {
        var out: [Int32] = [], todo = [pid]
        while let p = todo.popLast() {
            for c in table where c.ppid == p && !out.contains(c.pid) && c.pid != pid { out.append(c.pid); todo.append(c.pid) }
        }
        return out
    }

    static func inside(_ path: String, _ roots: [String]) -> Bool { roots.contains { path == $0 || path.hasPrefix($0 + "/") } }

    static func containers(_ psJson: String, roots: [String]) -> [RuntimeCard] {
        psJson.split(separator: "\n").compactMap { line in
            guard let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: String] else { return nil }
            let l = DiskScan.labels(o["Labels"] ?? "")
            guard inside(l["com.docker.compose.project.working_dir"] ?? "", roots) else { return nil }
            let names = o["Names"] ?? ""
            return RuntimeCard(id: "d:" + (o["ID"] ?? names), origin: o["State"] == "running" ? .docker : .stopped,
                               name: l["com.docker.compose.service"] ?? names, command: names, meta: o["Status"] ?? "",
                               ports: hostPorts(o["Ports"] ?? ""), pid: nil, container: o["ID"], session: nil)
        }
    }

    private static func card(_ p: Proc, id: String, origin: RuntimeCard.Origin, meta: String, ports: [Int], session: String?) -> RuntimeCard {
        let first = p.args.split(separator: " ").first.map(String.init) ?? p.args
        // Claude Code's binary is named after its version (…/claude/versions/2.1.347): call it claude, as terminals do.
        let name = first.contains("/claude/versions/") ? "claude" : (first as NSString).lastPathComponent
        // The command is shown with the program's name instead of its full path, so the arguments stay visible.
        return RuntimeCard(id: id, origin: origin, name: name, command: String((name + p.args.dropFirst(first.count)).prefix(120)),
                           meta: meta, ports: ports, pid: p.pid, container: nil, session: session)
    }

    static func snapshot(roots: [String], sessions: [SessionInfo]) -> [RuntimeCard] {
        if let root = roots.first, let (far, id) = Far.project(root) { return far.runtime(id) }
        var docker: [RuntimeCard] = []
        if let bin = DiskScan.dockerBinary() {
            let r = DiskScan.run(bin, ["ps", "-a", "--no-trunc", "--format", "{{json .}}"])
            if r.ok { docker = containers(r.out, roots: roots) }
        }
        let table = parsePs(DiskScan.run("/bin/ps", ["-axo", "pid=,ppid=,args="]).out)
        let listen = parseListen(DiskScan.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpn"]).out)
        var terms: [RuntimeCard] = [], owned = Set<Int32>()
        for s in sessions {
            let shell = Int32(s.pid)
            owned.insert(shell)
            owned.formUnion(descendants(of: shell, in: table))
            for c in table where c.ppid == shell {
                let ports = ([c.pid] + descendants(of: c.pid, in: table)).flatMap { listen[$0] ?? [] }
                terms.append(card(c, id: "t:\(c.pid)", origin: .terminal, meta: "Session " + s.title, ports: Array(Set(ports)).sorted(), session: s.id))
            }
        }
        var locals: [RuntimeCard] = []
        let free = listen.keys.filter { !owned.contains($0) }.sorted()
        if !free.isEmpty {
            let cwds = parseCwd(DiskScan.run("/usr/sbin/lsof", ["-a", "-d", "cwd", "-p", free.map(String.init).joined(separator: ","), "-Fpn"]).out)
            for pid in free {
                guard let cwd = cwds[pid], inside(cwd, roots), let p = table.first(where: { $0.pid == pid }) else { continue }
                locals.append(card(p, id: "l:\(pid)", origin: .local, meta: cwd.abbreviatingHome, ports: listen[pid] ?? [], session: nil))
            }
        }
        func sorted(_ a: [RuntimeCard]) -> [RuntimeCard] { a.sorted { $0.name < $1.name } }
        return sorted(docker) + sorted(terms) + sorted(locals)
    }
}
