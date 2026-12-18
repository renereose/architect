import Foundation

/// Thin wrapper over the `git` command line. Every call blocks, so call it off the main actor
/// (the few calls made on it are single, fast queries).
enum Git {
    struct Worktree: Hashable {
        let path: String
        let branch: String
    }

    struct State: Equatable {
        var branch = ""
        var branches: [String] = []
        var worktrees: [Worktree] = []
    }

    struct Commit: Equatable { let hash, author, when, subject: String }

    struct Recent: Equatable {
        var commits: [Commit] = []
        var ahead = 0, behind = 0  // against the upstream branch; 0 when there is none
    }

    /// The last commits and the distance to the upstream branch; nil when `dir` is not in a repository.
    static func recent(in dir: String, limit: Int = 5) -> Recent? {
        guard run(["rev-parse", "--git-dir"], in: dir).ok else { return nil }
        var r = Recent()
        let log = run(["log", "-\(limit)", "--format=%h%x1f%an%x1f%cr%x1f%s"], in: dir)  // fails before the first commit
        if log.ok {
            r.commits = log.out.split(separator: "\n").compactMap {
                let f = $0.split(separator: "\u{1f}", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
                return f.count == 4 ? Commit(hash: f[0], author: f[1], when: f[2], subject: f[3]) : nil
            }
        }
        let counts = run(["rev-list", "--left-right", "--count", "@{upstream}...HEAD"], in: dir)
        let n = counts.ok ? counts.out.split(whereSeparator: \.isWhitespace).compactMap { Int($0) } : []
        if n.count == 2 { r.behind = n[0]; r.ahead = n[1] }
        return r
    }

    /// Runs `git -C dir args`. `out` is stdout on success and stderr on failure.
    @discardableResult
    static func run(_ args: [String], in dir: String) -> (ok: Bool, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir] + args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (false, "git could not be started") }
        // ponytail: reads stdout to the end before stderr; fine for these small outputs, would stall on a
        // command that writes more than a pipe buffer (64 KB) of errors first.
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let ok = p.terminationStatus == 0
        return (ok, String(decoding: ok ? o : e, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// One changed stretch of an open file against HEAD, for the editor's gutter. `line` is 1-based and at least 1.
    /// A `removed` hunk has no lines of its own: it is drawn at the edge of the line `line`, below it unless `top`.
    struct Hunk: Equatable {
        enum Kind: String { case added, changed, removed }
        let kind: Kind
        let line: Int
        let count: Int
        var top = false
    }

    /// Parses the `@@ -a,b +c,d @@` headers of `git diff -U0`. No count means 1; a count of 0 on the old side is an
    /// insertion after line c, on the new side a deletion after line c (c is 0 when it was above the first line).
    static func parseHunks(_ diff: String) -> [Hunk] {
        diff.split(separator: "\n").compactMap { row in
            guard row.hasPrefix("@@ -") else { return nil }
            let f = row.split(separator: " ")
            guard f.count >= 3 else { return nil }
            func span(_ s: Substring) -> (start: Int, count: Int)? {
                let p = s.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
                guard let a = p.first.flatMap({ Int($0) }) else { return nil }
                return (a, p.count > 1 ? Int(p[1]) ?? 1 : 1)
            }
            guard let old = span(f[1]), let new = span(f[2]) else { return nil }
            if old.count == 0 { return Hunk(kind: .added, line: new.start, count: new.count) }
            if new.count == 0 { return Hunk(kind: .removed, line: max(new.start, 1), count: old.count, top: new.start == 0) }
            return Hunk(kind: .changed, line: new.start, count: new.count)
        }
    }

    /// The open file's changes against HEAD; empty when it is not tracked, unchanged, or there is no commit yet.
    static func hunks(of path: String, in dir: String) -> [Hunk] {
        let r = run(["diff", "-U0", "--no-color", "--no-ext-diff", "HEAD", "--", path], in: dir)
        return r.ok ? parseHunks(r.out) : []
    }

    /// The file as HEAD has it. `path` is absolute, `dir` any folder of the repository.
    static func headText(of path: String, in dir: String) -> String? {
        // Not `run`: it trims the text. `./` makes the path relative to `dir`.
        let rel = path.hasPrefix(dir + "/") ? "./" + path.dropFirst(dir.count + 1) : path
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir, "show", "HEAD:" + rel]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    /// Puts the file back as HEAD has it (also in the index). Returns why it could not, or nil.
    static func revert(_ path: String, in dir: String) -> String? {
        let r = run(["checkout", "HEAD", "--", path], in: dir)
        return r.ok ? nil : r.out
    }

    /// Branch, local branches and worktrees of the repository `dir` is in; nil when it is not in one.
    static func state(in dir: String) -> State? {
        let current = run(["branch", "--show-current"], in: dir)
        guard current.ok else { return nil }
        var s = State()
        s.branch = current.out.isEmpty ? "detached @ " + run(["rev-parse", "--short", "HEAD"], in: dir).out : current.out
        s.branches = run(["branch", "--format=%(refname:short)"], in: dir).out
            .split(separator: "\n").map(String.init).filter { !$0.hasPrefix("(") }  // "(HEAD detached at …)"
        for line in run(["worktree", "list", "--porcelain"], in: dir).out.split(separator: "\n") {
            if line.hasPrefix("worktree ") {
                s.worktrees.append(Worktree(path: String(line.dropFirst(9)), branch: "detached"))
            } else if line.hasPrefix("branch refs/heads/"), let last = s.worktrees.popLast() {
                s.worktrees.append(Worktree(path: last.path, branch: String(line.dropFirst(18))))
            }
        }
        return s
    }

    /// Switches branch. Refuses while tracked files have uncommitted changes instead of carrying or
    /// stashing them. Returns an error message, or nil on success.
    static func switchBranch(_ name: String, in dir: String) -> String? {
        let changes = run(["status", "--porcelain", "--untracked-files=no"], in: dir)
        guard changes.ok else { return changes.out }
        if !changes.out.isEmpty { return "There are uncommitted changes in \(dir). Commit or stash them first." }
        let r = run(["switch", name], in: dir)
        return r.ok ? nil : r.out
    }

    /// Checks `branch` out (creating it if it does not exist) in a new folder next to the repository:
    /// `<repo>.worktrees/<branch>`. Returns the folder, or an error message.
    static func addWorktree(branch: String, repo: String) -> (path: String?, error: String?) {
        let name = branch.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.hasPrefix("-") else { return (nil, "Not a valid branch name.") }
        let repoURL = URL(fileURLWithPath: repo)
        let path = repoURL.deletingLastPathComponent()
            .appendingPathComponent(repoURL.lastPathComponent + ".worktrees")
            .appendingPathComponent(name.replacingOccurrences(of: "/", with: "-")).path
        let exists = run(["show-ref", "--verify", "--quiet", "refs/heads/" + name], in: repo).ok
        let r = run(["worktree", "add"] + (exists ? [path, name] : ["-b", name, path]), in: repo)
        return r.ok ? (path, nil) : (nil, r.out)
    }

    /// The main checkout of the repository `dir` belongs to, whichever worktree `dir` is in.
    static func mainCheckout(of dir: String) -> String? {
        let r = run(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: dir)
        guard r.ok, r.out.hasSuffix("/.git") else { return nil }
        return String(r.out.dropLast(5))
    }
}

extension String {
    /// The path with symlinks resolved, for comparing paths from git (/private/tmp) with stored ones (/tmp).
    var realPath: String { URL(fileURLWithPath: self).resolvingSymlinksInPath().path }
}
