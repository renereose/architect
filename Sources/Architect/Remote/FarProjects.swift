import Foundation

/// The projects of a paired computer as its `Store` here holds them, kept the same as there. A change goes over as an
/// edit, only what is different, so what an agent there changes at the same time stays. The edits are described in
/// `windows/src-tauri/src/far.rs`.
@MainActor
final class FarProjects {
    typealias Object = [String: Any]
    private let far: Far
    private unowned let store: Store
    /// What the computer had last, by its own ids: each project as `there` writes it.
    private var known: [String: Object] = [:]
    private var order: [String] = []
    private var hashes: [String: String] = [:]
    /// Projects this version can't read, which are left out.
    private var unread: Set<String> = []
    private var busy = false, again = false
    private var soon: Task<Void, Never>?
    /// Why a change could not be saved there.
    var failed: (String) -> Void = { _ in }

    init(_ far: Far, _ store: Store) { self.far = far; self.store = store }

    /// Something changed, here or there. Typing sends one change, not one a letter.
    func changed() {
        guard soon == nil else { return }
        soon = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.soon = nil
            try? await self?.sync()
        }
    }

    /// Sends what changed here and takes what changed there. `roll`: the computer ends cycles whose last day has passed.
    func sync(roll: Bool = false) async throws {
        while busy { try? await Task.sleep(for: .milliseconds(30)) }
        busy = true
        defer { busy = false; if again { again = false; changed() } }
        let sent = mine()
        let answer: Object
        do { answer = try await far.ask("far_projects", ask(sent, roll: roll)) as? Object ?? [:] } catch let e as FarError {
            guard !known.isEmpty else { throw e }
            // It refused the change: go on with what is there.
            failed(e.text)
            answer = try await far.ask("far_projects", ["have": [:], "edits": [:], "roll": false]) as? Object ?? [:]
            return take(answer, sent: mine())
        }
        take(answer, sent: sent)
    }

    /// Sends what is left, for when the app quits.
    func flush() {
        let sent = mine(), ask = ask(sent, roll: false)
        if (ask["edits"] as? Object)?.isEmpty == false || ask["order"] != nil { _ = try? far.call("far_projects", ask) }
    }

    private func ask(_ sent: [(id: String, object: Object)], roll: Bool) -> Object {
        var edits: Object = [:]
        for p in sent { if let old = known[p.id], let e = Self.edit(old, p.object) { edits[p.id] = e } }
        var ask: Object = ["have": hashes, "edits": edits, "roll": roll]
        let now = sent.map(\.id)
        if now != order.filter(Set(now).contains) { ask["order"] = now }
        return ask
    }

    private func mine() -> [(id: String, object: Object)] {
        store.projects.compactMap { p in far.project(p.id).map { ($0, Self.there(p, id: $0)) } }
    }

    private func take(_ answer: Object, sent: [(id: String, object: Object)]) {
        let was = Dictionary(sent.map { ($0.id, $0.object) }, uniquingKeysWith: { a, _ in a })
        let now = Dictionary(mine().map { ($0.id, $0.object) }, uniquingKeysWith: { a, _ in a })
        var fresh: [String: Project] = [:]
        for object in answer["projects"] as? [Object] ?? [] {
            guard let id = object["id"] as? String, let p = Self.here(object, on: far.id) else {
                if unread.insert(object["id"] as? String ?? "").inserted { failed("This Mac can't read \(object["name"] as? String ?? "a project") of the other computer. Is Architect up to date here?") }
                continue
            }
            fresh[id] = p
            known[id] = Self.there(p, id: id)
        }
        far.limited = answer["limited"] as? Bool == true
        order = answer["order"] as? [String] ?? order
        hashes = (answer["hashes"] as? [String: String] ?? hashes).filter { known[$0.key] != nil }
        known = known.filter { order.contains($0.key) }
        var ids: [(id: String, project: Project)] = []
        for id in order {
            guard var p = fresh[id] ?? store.projects.first(where: { far.project($0.id) == id }), let there = known[id] else { continue }
            // What was changed here while the answer was under way comes on top of it, and goes over next.
            if fresh[id] != nil, let a = was[id], let b = now[id], let more = Self.edit(a, b), let new = Self.here(Self.apply(more, to: there) as? Object ?? there, on: far.id) {
                p = new
                again = true
            }
            ids.append((id, p))
        }
        far.use(projects: ids)
        store.take(ids.map(\.project))
    }

    // MARK: here and there

    /// A project as the computer writes it, which is what this app reads and writes too, but for the ids and paths.
    nonisolated static func there(_ p: Project, id: String) -> Object {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(p), var o = try? JSONSerialization.jsonObject(with: data) as? Object else { return [:] }
        o["id"] = id
        paths(&o, FarPath.native)
        return o
    }

    nonisolated static func here(_ object: Object, on computer: String) -> Project? {
        var o = object
        guard let id = o["id"] as? String else { return nil }
        o["id"] = RemoteKey(computer, id).uuid.uuidString
        paths(&o) { FarPath.here($0, on: computer) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? JSONSerialization.data(withJSONObject: o)).flatMap { try? decoder.decode(Project.self, from: $0) }
    }

    nonisolated private static func paths(_ o: inout Object, _ change: (String) -> String) {
        for key in ["path", "worktree"] { if let p = o[key] as? String { o[key] = change(p) } }
        if var all = o["claudeSessions"] as? [Object] {
            for i in all.indices { if let p = all[i]["cwd"] as? String { all[i]["cwd"] = change(p) } }
            o["claudeSessions"] = all
        }
    }

    // MARK: edits

    /// What makes `new` of `old`; nil when they are the same.
    nonisolated static func edit(_ old: Any?, _ new: Any?) -> Any? {
        guard let new else { return old == nil ? nil : ["-": true] }
        guard let old else { return ["=": new] }
        if (old as? NSObject)?.isEqual(new) == true { return nil }
        if let a = old as? Object, let b = new as? Object {
            let keys = Set(a.keys).union(b.keys).reduce(into: Object()) { found, k in found[k] = edit(a[k], b[k]) }
            return keys.isEmpty ? nil : ["{": keys]
        }
        guard let a = old as? [Any], let b = new as? [Any] else { return ["=": new] }
        if let a = byID(a), let b = byID(b), !(a.ids.isEmpty && b.ids.isEmpty) {
            var e: Object = [:]
            let gone = a.ids.filter { b.all[$0] == nil }, added = b.ids.filter { a.all[$0] == nil }, stay = a.ids.filter { b.all[$0] != nil }
            if !gone.isEmpty { e["remove"] = gone }
            if !added.isEmpty { e["add"] = added.map { b.all[$0]! } }
            let changed = stay.reduce(into: Object()) { found, id in found[id] = edit(a.all[id], b.all[id]) }
            if !changed.isEmpty { e["set"] = changed }
            if stay + added != b.ids { e["order"] = b.ids }
            return e.isEmpty ? nil : ["[": e]
        }
        if !a.isEmpty, b.count > a.count, (Array(b.prefix(a.count)) as NSArray).isEqual(to: a) { return ["+": Array(b.dropFirst(a.count))] }
        return ["=": new]
    }

    /// A list of things with ids of their own; an empty one counts too.
    nonisolated private static func byID(_ list: [Any]) -> (ids: [String], all: [String: Object])? {
        var ids: [String] = [], all: [String: Object] = [:]
        for case let item in list {
            guard let o = item as? Object, let id = o["id"] as? String, all[id] == nil else { return nil }
            ids.append(id)
            all[id] = o
        }
        return (ids, all)
    }

    nonisolated static func apply(_ edit: Any, to old: Any?) -> Any? {
        guard let e = edit as? Object, let (kind, by) = e.first else { return old }
        switch kind {
        case "=": return by
        case "-": return nil
        case "+": return (old as? [Any] ?? []) + (by as? [Any] ?? [])
        case "{":
            var o = old as? Object ?? [:]
            for (key, e) in by as? Object ?? [:] { o[key] = apply(e, to: o[key]) }
            return o
        case "[":
            let by = by as? Object ?? [:], gone = Set(by["remove"] as? [String] ?? []), set = by["set"] as? Object ?? [:]
            var all = (old as? [Object] ?? []).filter { !gone.contains($0["id"] as? String ?? "") }
            for i in all.indices { if let e = set[all[i]["id"] as? String ?? ""] { all[i] = apply(e, to: all[i]) as? Object ?? all[i] } }
            for new in by["add"] as? [Object] ?? [] where !all.contains(where: { $0["id"] as? String == new["id"] as? String }) { all.append(new) }
            if let order = by["order"] as? [String] {
                let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
                all = all.enumerated().sorted { (rank[$0.element["id"] as? String ?? ""] ?? .max, $0.offset) < (rank[$1.element["id"] as? String ?? ""] ?? .max, $1.offset) }.map(\.element)
            }
            return all
        default: return old
        }
    }
}
