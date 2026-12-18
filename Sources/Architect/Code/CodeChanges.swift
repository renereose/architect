import Foundation

/// One changed file in the Changes panel. `path` is relative to the project folder.
struct Change: Equatable, Identifiable {
    /// `branch` is the read-only view against the branch point, where staging does not apply.
    enum Group: String { case staged, unstaged, untracked, branch }
    let group: Group
    let path: String
    var oldPath: String?  // before a rename
    let letter: String  // M A D R, U for untracked, ! for a merge conflict
    var added: Int?  // nil when git has no count (binary) or it was not worth reading
    var removed: Int?
    var binary = false
    var id: String { group.rawValue + ":" + path }
}

struct ChangeList: Equatable {
    var staged: [Change] = [], unstaged: [Change] = [], untracked: [Change] = [], branch: [Change] = []
    var note: String?  // why there is no list: not a repository, no branch to compare with
    var all: [Change] { branch + staged + unstaged + untracked }
    var fileCount: Int { Set(all.map(\.path)).count }
}

/// One `@@` block of a diff, with the lines as git wrote them (so it can be a patch of its own).
struct DiffHunk: Equatable {
    let text: String
    let oldStart, oldCount, newStart, newCount: Int
    /// The first line on the new side that is added, or where the first removed line was.
    let firstChange: Int
}

/// Reading and parsing what git says about the changes of a project. All blocking: call it off the main actor.
enum CodeChanges {
    struct Counts: Equatable { var added = 0, removed = 0, binary = false }

    /// `git diff --numstat -z`: "added TAB removed TAB path NUL", and for a rename "added TAB removed TAB NUL old NUL new NUL".
    /// A binary file has "-" for both counts. Keyed by the path as it is now.
    static func parseNumstat(_ out: String) -> [String: Counts] {
        var found: [String: Counts] = [:]
        var parts = out.split(separator: "\0", omittingEmptySubsequences: false).makeIterator()
        while let row = parts.next() {
            let f = row.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard f.count == 3 else { continue }
            var path = String(f[2])
            if path.isEmpty { _ = parts.next(); path = parts.next().map(String.init) ?? "" }
            guard !path.isEmpty else { continue }
            found[path] = f[0] == "-" ? Counts(binary: true) : Counts(added: Int(f[0]) ?? 0, removed: Int(f[1]) ?? 0)
        }
        return found
    }

    /// `git diff --name-status -z`: "M NUL path NUL", and for a rename "R100 NUL old NUL new NUL".
    static func parseNameStatus(_ out: String) -> [(letter: String, path: String, old: String?)] {
        var rows: [(String, String, String?)] = []
        var parts = out.split(separator: "\0", omittingEmptySubsequences: true).makeIterator()
        while let code = parts.next(), let first = code.first {
            guard let a = parts.next().map(String.init) else { break }
            if first == "R" || first == "C" {
                guard let b = parts.next().map(String.init) else { break }
                rows.append(("R", b, a))
            } else {
                rows.append((String(first), a, nil))
            }
        }
        return rows
    }

    /// Splits `git status --porcelain -z -uall` into the three groups, with the counts of the two numstats.
    /// `prefix` is the project folder's path inside the repository ("" at the top); changes outside it are dropped.
    static func parse(status: String, staged: [String: Counts], unstaged: [String: Counts], prefix: String = "") -> ChangeList {
        var list = ChangeList()
        var parts = status.split(separator: "\0", omittingEmptySubsequences: true).makeIterator()
        func make(_ group: Change.Group, _ path: String, _ old: String?, _ letter: String, _ n: Counts?) -> Change {
            Change(group: group, path: path, oldPath: old, letter: letter, added: n.flatMap { $0.binary ? nil : $0.added },
                   removed: n.flatMap { $0.binary ? nil : $0.removed }, binary: n?.binary ?? false)
        }
        while let entry = parts.next() {
            guard entry.count > 3 else { continue }
            let x = entry[entry.startIndex], y = entry[entry.index(after: entry.startIndex)]
            var path = String(entry.dropFirst(3)), old: String?
            if "RC".contains(x) || "RC".contains(y) { old = parts.next().map(String.init) }  // the old name follows
            guard path.hasPrefix(prefix) else { continue }
            path.removeFirst(prefix.count)
            if let o = old { old = o.hasPrefix(prefix) ? String(o.dropFirst(prefix.count)) : nil }
            if x == "?" {
                list.untracked.append(make(.untracked, path, nil, "U", nil))
            } else if x == "U" || y == "U" || (x == "A" && y == "A") || (x == "D" && y == "D") {
                list.unstaged.append(make(.unstaged, path, nil, "!", unstaged[path]))
            } else {
                if x != " " { list.staged.append(make(.staged, path, old, x == "C" ? "R" : String(x), staged[path])) }
                if y != " " { list.unstaged.append(make(.unstaged, path, nil, String(y), unstaged[path])) }
            }
        }
        for k in [\ChangeList.staged, \.unstaged, \.untracked] { list[keyPath: k].sort { $0.path < $1.path } }
        return list
    }

    /// The list for `root`: against the last commit (staged, changes, untracked), or read-only against the branch point.
    static func load(in root: String, branchPoint: Bool) -> ChangeList {
        guard Git.run(["rev-parse", "--git-dir"], in: root).ok else { return ChangeList(note: "Not a git repository.") }
        let diff = ["diff", "--no-ext-diff", "--relative", "-z"]
        if branchPoint {
            guard let b = Git.branchPoint(in: root) else { return ChangeList(note: "There is no main or master branch to compare with.") }
            let names = parseNameStatus(Git.raw(diff + ["-M", "--name-status", b.base], in: root).out)
            let counts = parseNumstat(Git.raw(diff + ["-M", "--numstat", b.base], in: root).out)
            var list = ChangeList()
            list.branch = names.map { n in
                let c = counts[n.path]
                return Change(group: .branch, path: n.path, oldPath: n.old, letter: n.letter, added: c.flatMap { $0.binary ? nil : $0.added },
                              removed: c.flatMap { $0.binary ? nil : $0.removed }, binary: c?.binary ?? false)
            }.sorted { $0.path < $1.path }
            return list
        }
        let prefix = Git.run(["rev-parse", "--show-prefix"], in: root).out
        var list = parse(status: Git.raw(["status", "--porcelain", "-z", "-uall"], in: root).out,
                         staged: parseNumstat(Git.raw(diff + ["-M", "--cached", "--numstat"], in: root).out),
                         unstaged: parseNumstat(Git.raw(diff + ["--numstat"], in: root).out), prefix: prefix)
        // Git has no numstat for files it does not track: count their lines (ponytail: the first 100, up to 256 KB each).
        for i in list.untracked.indices.prefix(100) {
            let path = root + "/" + list.untracked[i].path
            guard ((try? FileManager.default.attributesOfItem(atPath: path.realPath)[.size]) as? Int ?? 0) <= 256_000 else { continue }
            switch CodeFiles.read(path) {
            case .text(let t): list.untracked[i].added = t.isEmpty ? 0 : t.split(separator: "\n", omittingEmptySubsequences: false).count - (t.hasSuffix("\n") ? 1 : 0); list.untracked[i].removed = 0
            case .binary: list.untracked[i].binary = true
            default: break
            }
        }
        return list
    }

    /// Both sides of the diff of a change. `base` is the branch point for a `.branch` change.
    static func sides(of c: Change, in root: String, base: String?) -> (left: Loaded, right: Loaded) {
        let file = CodeFiles.read(root + "/" + c.path)
        switch c.group {
        case .untracked: return (.text(""), file)
        case .unstaged: return (Git.blob("", c.path, in: root), file)
        case .staged: return (Git.blob("HEAD", c.oldPath ?? c.path, in: root), Git.blob("", c.path, in: root))
        case .branch: return (Git.blob(base ?? "HEAD", c.oldPath ?? c.path, in: root), file)
        }
    }

    /// Splits the output of `git diff` for one file into the lines before the first `@@` and the hunks.
    static func splitDiff(_ diff: String) -> (header: String, hunks: [DiffHunk]) {
        var lines = diff.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        var header = "", blocks: [[String]] = []
        for line in lines {
            if line.hasPrefix("@@ ") { blocks.append([line]) } else if blocks.isEmpty { header += line + "\n" } else { blocks[blocks.count - 1].append(line) }
        }
        return (header, blocks.compactMap { hunk($0) })
    }

    private static func hunk(_ lines: [String]) -> DiffHunk? {
        let f = lines[0].split(separator: " ")
        func span(_ s: Substring) -> (Int, Int)? {
            let p = s.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
            guard let a = p.first.flatMap({ Int($0) }) else { return nil }
            return (a, p.count > 1 ? Int(p[1]) ?? 1 : 1)
        }
        guard f.count >= 3, f[0] == "@@", let old = span(f[1]), let new = span(f[2]) else { return nil }
        var line = new.0, first = new.0
        for l in lines.dropFirst() {
            if l.hasPrefix("+") || l.hasPrefix("-") { first = line; break }
            if l.hasPrefix(" ") { line += 1 }
        }
        return DiffHunk(text: lines.map { $0 + "\n" }.joined(), oldStart: old.0, oldCount: old.1, newStart: new.0, newCount: new.1, firstChange: first)
    }

    /// The one-file patch of hunk `i`: the lines before the first `@@`, then that hunk.
    static func patch(_ split: (header: String, hunks: [DiffHunk]), _ i: Int) -> String? {
        split.hunks.indices.contains(i) ? split.header + split.hunks[i].text : nil
    }

    /// The diff a staged or unstaged file's hunks come from (three lines of context, as `git apply` likes it).
    static func hunks(of c: Change, in root: String) -> (header: String, hunks: [DiffHunk]) {
        guard c.group == .staged || c.group == .unstaged else { return ("", []) }
        let r = Git.raw(["diff", "--no-color", "--no-ext-diff", "-U3"] + (c.group == .staged ? ["--cached"] : []) + ["--", c.path], in: root)
        return r.ok ? splitDiff(r.out) : ("", [])
    }

    /// Commits the index with `message` as typed. With `staging`, everything in that list (changes and untracked files) is
    /// staged first. Returns git's own words when it fails.
    static func commit(_ message: String, staging list: ChangeList?, in root: String) -> String? {
        if let list, let why = Git.stage((list.unstaged + list.untracked).map(\.path), in: root) { return why }
        return Git.commit(message, in: root)
    }
}
