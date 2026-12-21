import Foundation

/// The other git worktrees of each project, with whether main already has everything in them.
enum StorageWorktrees {
    /// The branch worktrees are compared with: what origin points at, else a local main or master.
    static func mainBranch(_ repo: String) -> String? {
        let r = Git.run(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], in: repo)
        if r.ok, !r.out.isEmpty { return r.out }
        return ["main", "master"].first { Git.run(["rev-parse", "--verify", "--quiet", "refs/heads/" + $0], in: repo).ok }
    }

    /// One row per worktree. `merged` is true when its HEAD is in the main branch (local or the remote's), so removing
    /// it loses no commit; a worktree with uncommitted changes is never called merged.
    static func scan(projects: [String], home: String = DiskScan.home) -> [DiskItem] {
        var items: [DiskItem] = []
        for repo in projects {
            let trees = DiskScan.worktrees(repo)
            guard !trees.isEmpty else { continue }
            let main = mainBranch(repo)
            let targets = Set([main, main.map { $0.replacingOccurrences(of: "origin/", with: "") }].compactMap { $0 })
            for path in trees where FileManager.default.fileExists(atPath: path) {
                let branch = Git.run(["rev-parse", "--abbrev-ref", "HEAD"], in: path)
                let when = Git.run(["log", "-1", "--format=%ct"], in: path)
                let dirty = !Git.run(["status", "--porcelain"], in: path).out.isEmpty
                let inMain = targets.contains { Git.run(["merge-base", "--is-ancestor", "HEAD", $0], in: path).ok }
                let ahead = main.flatMap { Int(Git.run(["rev-list", "--count", $0 + "..HEAD"], in: path).out) } ?? 0
                let state = dirty ? "has uncommitted changes" : inMain ? "already in \(main ?? "main")" : main == nil ? "no main branch found"
                    : "\(ahead) commit\(ahead == 1 ? "" : "s") not in \(main!)"
                items.append(DiskItem(id: "worktree:" + path, kind: .worktree, name: path.replacingOccurrences(of: home, with: "~"),
                                      detail: (branch.ok ? branch.out : "unknown") + " · " + state, bytes: DiskScan.du(path), path: path,
                                      removal: .worktree(repo: repo, path: path), section: StorageSection.worktrees,
                                      changed: when.ok ? TimeInterval(when.out).map { Date(timeIntervalSince1970: $0) } : nil,
                                      owner: repo, merged: inMain && !dirty))
            }
        }
        return items
    }
}
