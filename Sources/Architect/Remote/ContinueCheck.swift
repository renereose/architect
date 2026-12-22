import Foundation

/// What has to be so before a project of this Mac can go on on another computer: that one gets the code from the
/// project's git remote, so everything has to be there.
struct ContinueCheck: Equatable {
    var remote = "", branch = ""
    /// Why it can't go; nil when it can.
    var blocked: String?
    /// The current branch is not (all) on the remote yet.
    var toPush = false
    /// Other branches with commits that are only here.
    var stay: [String] = []
    /// What git ignores, so what is not in the remote: settings with secrets, data, models.
    var ignored: [String] = []

    /// Blocking.
    static func run(in folder: String) -> ContinueCheck {
        var c = ContinueCheck()
        guard Git.run(["rev-parse", "--git-dir"], in: folder).ok else { c.blocked = "The project is not a git repository."; return c }
        let branch = Git.run(["symbolic-ref", "--quiet", "--short", "HEAD"], in: folder)
        guard branch.ok, !branch.out.isEmpty else { c.blocked = "No branch is checked out."; return c }
        c.branch = branch.out
        let remote = Git.run(["remote", "get-url", "origin"], in: folder)
        guard remote.ok, !remote.out.isEmpty else { c.blocked = "The project has no remote named origin, such as a repository on GitHub."; return c }
        c.remote = plain(remote.out)
        let changes = Git.run(["status", "--porcelain"], in: folder).out.split(separator: "\n").count
        if changes > 0 { c.blocked = changes == 1 ? "One file has changes that are not committed." : "\(changes) files have changes that are not committed."; return c }
        func missing(_ branch: String) -> Bool {
            // Not where it is pushed to by name, so not reachable there under the name the other computer asks for.
            let there = Git.run(["rev-list", "--count", "refs/remotes/origin/\(branch)..refs/heads/\(branch)"], in: folder)
            return !there.ok || there.out != "0"
        }
        c.toPush = missing(c.branch)
        let only = Git.run(["for-each-ref", "--format=%(refname:short)", "refs/heads"], in: folder).out.split(separator: "\n").map(String.init)
        c.stay = only.filter { b in b != c.branch && Git.run(["rev-list", "--count", "refs/heads/\(b)", "--not", "--remotes"], in: folder).out != "0" }
        c.ignored = Git.run(["ls-files", "--others", "--ignored", "--exclude-standard", "--directory"], in: folder).out.split(separator: "\n").map(String.init)
            .filter { path in !["node_modules/", ".DS_Store", ".build/", "target/", "__pycache__/", ".venv/"].contains { path == $0 || path.hasSuffix("/" + $0) } }
        return c
    }

    /// Without a password or token in it: the other computer has its own login.
    static func plain(_ remote: String) -> String {
        guard var u = URLComponents(string: remote), u.scheme?.hasPrefix("http") == true, u.user != nil else { return remote }
        (u.user, u.password) = (nil, nil)
        return u.string ?? remote
    }

    /// Blocking. Nil when it worked, else what git said.
    static func push(_ branch: String, in folder: String) -> String? {
        let r = Git.run(["push", "--set-upstream", "origin", "refs/heads/\(branch):refs/heads/\(branch)"], in: folder)
        return r.ok ? nil : r.out
    }
}
