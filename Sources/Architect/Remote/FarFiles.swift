import Foundation

/// Files and git of a paired computer. Blocking, as what they stand in for: CodeFiles, CodeSearch and Git call these for
/// a path that is not on this Mac.
extension Far {
    /// The arguments that name a file there: its folder as the root, and its name.
    private static func file(_ there: String) -> [String: Any] {
        let p = there as NSString
        return ["project": "folder:" + p.deletingLastPathComponent, "path": p.lastPathComponent]
    }

    struct Stat { let isDir: Bool, size: Int, modified: Date }

    func stat(_ there: [String]) -> [Stat?] {
        let all = (try? call("far_stat", ["paths": there])) as? [Any] ?? []
        return there.indices.map { i in
            guard all.indices.contains(i), let s = all[i] as? [String: Any], let at = s["at"] as? Int else { return nil }
            return Stat(isDir: s["dir"] as? Bool == true, size: s["size"] as? Int ?? 0, modified: Self.date(at))
        }
    }

    private static func date(_ milliseconds: Int) -> Date { Date(timeIntervalSince1970: Double(milliseconds) / 1000) }

    /// git in the folder `there`. Nil output bytes stand for a file that is not text.
    func git(_ args: [String], in there: String, input: String? = nil) -> (ok: Bool, out: String, err: String, binary: Bool) {
        let mine = "/pc:\(id)/"
        var ask: [String: Any] = ["folder": there, "args": args.map { $0.hasPrefix(mine) ? FarPath.split($0)!.there : $0 }]
        ask["input"] = input
        do {
            let r = try call("far_git", ask, seconds: 120) as? [String: Any] ?? [:]
            return (r["code"] as? Int == 0, r["out"] as? String ?? "", r["err"] as? String ?? "", r["binary"] as? Bool == true)
        } catch { return (false, "", error.localizedDescription, false) }
    }

    func list(_ there: String, hidden: [String]) -> [DirEntry] {
        let all = (try? call("code_list", ["project": "folder:" + there, "dir": "", "hidden": hidden])) as? [[String: Any]] ?? []
        let folder = FarPath.here(there, on: id)
        return all.compactMap { e in (e["name"] as? String).map { DirEntry(name: $0, path: folder + "/" + $0, isDir: e["dir"] as? Bool == true) } }
    }

    func read(_ there: String, max: Int) -> Loaded {
        guard let r = (try? call("code_read", Self.file(there).merging(["max": max]) { $1 })) as? [String: Any] else { return .missing }
        switch r["kind"] as? String {
        case "text": return .text(r["text"] as? String ?? "")
        case "large": return .tooLarge
        case "binary": return .binary
        default: return .missing
        }
    }

    func save(_ text: String, to there: String, base: String?) -> Saved {
        var ask = Self.file(there)
        ask["text"] = text
        ask["base"] = base
        do {
            let r = try call("code_save", ask, seconds: 120) as? [String: Any] ?? [:]
            if r["kind"] as? String == "conflict" { return .conflict }
            // "nanoseconds:size", as precise as `stat` gives it.
            let at = (r["stamp"] as? String)?.split(separator: ":").first.flatMap { Int($0) }
            return .saved(at.map { Self.date($0 / 1_000_000) })
        } catch { return .failed(error.localizedDescription) }
    }

    /// From the nearest folder that is there: the ones on the way are made too.
    func create(_ there: String, folder: Bool) -> String? {
        var above = [(there as NSString).deletingLastPathComponent]
        while case let up = (above.last! as NSString).deletingLastPathComponent, up != above.last!, !up.isEmpty { above.append(up) }
        let found = stat(above)
        guard let i = found.firstIndex(where: { $0?.isDir == true }) else { return "Its folder can't be found." }
        let name = there.dropFirst(above[i].count + (above[i].hasSuffix("/") ? 0 : 1))
        return failure { try call("code_create", ["project": "folder:" + above[i], "path": String(name), "folder": folder]) }
    }

    /// Within its folder, as everything here asks for.
    func rename(_ there: String, to name: String) -> String? {
        failure { try call("code_rename", Self.file(there).merging(["name": name]) { $1 }) }
    }

    /// To its Recycle Bin.
    func trash(_ there: String) throws { try call("code_delete", Self.file(there)) }

    func files(in there: String, hidden: [String]) -> [String] {
        ((try? call("code_files", ["project": "folder:" + there, "hidden": hidden])) as? [String: Any])?["files"] as? [String] ?? []
    }

    func search(_ query: String, in there: String, caseSensitive: Bool, regex: Bool) -> SearchResult {
        do {
            let r = try call("code_search", ["project": "folder:" + there, "query": query, "case": caseSensitive, "word": false, "regex": regex,
                                             "hidden": [".git"], "max": CodeFiles.maxBytes]) as? [String: Any] ?? [:]
            let hits = (r["hits"] as? [[String: Any]] ?? []).compactMap { h -> SearchHit? in
                guard let path = h["path"] as? String, let line = h["line"] as? Int, let text = h["text"] as? String else { return nil }
                // The line comes without its start; spaces in its place keep the columns, and the list trims them.
                let cut = (h["column"] as? Int ?? 0) - ((h["marks"] as? [[Int]])?.first?.first ?? 0)
                return SearchHit(path: path, line: line, text: String(repeating: " ", count: max(cut, 0)) + text)
            }
            return SearchResult(hits: hits, capped: r["capped"] as? Bool == true)
        } catch { return SearchResult(error: error.localizedDescription) }
    }

    func failure(_ work: () throws -> Any) -> String? {
        do { _ = try work(); return nil } catch { return error.localizedDescription }
    }
}
