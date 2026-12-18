import Foundation

/// Self-test of the Changes panel: what feeds it (numstat and status parsers, the list, one-hunk patches) and what its
/// buttons do to a real repository. The web view is not driven here.
extension Check {
    static func changes(_ home: String) -> String? {
        // Parsers: a binary row, a rename (with spaces), counts and groups from status.
        let num = CodeChanges.parseNumstat("3\t1\ta b.txt\0-\t-\timg.png\00\t0\t\0old name.txt\0new name.txt\0")
        guard num == ["a b.txt": .init(added: 3, removed: 1), "img.png": .init(binary: true), "new name.txt": .init()] else { return "numstat parsed as \(num)" }
        let names = CodeChanges.parseNameStatus("M\0a.txt\0R100\0old.txt\0new.txt\0D\0gone.txt\0")
        guard names.map(\.letter) == ["M", "R", "D"], names[1].path == "new.txt", names[1].old == "old.txt" else { return "name-status parsed as \(names)" }
        let parsed = CodeChanges.parse(status: "MM both.txt\0A  new.txt\0 D gone.txt\0R  b.txt\0a.txt\0?? u.txt\0UU c.txt\0 M other/x.txt\0",
                                       staged: ["both.txt": .init(added: 1, removed: 1), "b.txt": .init(binary: true)], unstaged: ["both.txt": .init(added: 2, removed: 0)], prefix: "")
        guard parsed.staged.map(\.path) == ["b.txt", "both.txt", "new.txt"], parsed.staged[0].oldPath == "a.txt", parsed.staged[0].binary, parsed.staged[0].added == nil,
              parsed.unstaged.map(\.path) == ["both.txt", "c.txt", "gone.txt", "other/x.txt"], parsed.unstaged[0].added == 2, parsed.unstaged[1].letter == "!",
              parsed.untracked.map(\.path) == ["u.txt"], parsed.fileCount == 7 else { return "status grouped as \(parsed)" }
        let sub = CodeChanges.parse(status: " M sub/x.swift\0 M other/y.swift\0", staged: [:], unstaged: [:], prefix: "sub/")
        guard sub.unstaged.map(\.path) == ["x.swift"] else { return "prefix not applied: \(sub.unstaged.map(\.path))" }

        let fm = FileManager.default, repo = home + "/changes-repo"
        try? fm.createDirectory(atPath: repo, withIntermediateDirectories: true)
        if CodeChanges.load(in: repo, branchPoint: false).note == nil { return "a plain folder was taken for a repository" }
        Git.run(["init", "-q", "-b", "main"], in: repo)
        Git.run(["config", "user.name", "check"], in: repo)
        Git.run(["config", "user.email", "check@example.invalid"], in: repo)
        func write(_ name: String, _ text: String) { try? text.write(toFile: repo + "/" + name, atomically: true, encoding: .utf8) }
        func read(_ name: String) -> String { (try? String(contentsOfFile: repo + "/" + name, encoding: .utf8)) ?? "" }
        let lines = (1...30).map { "line \($0)" }
        write("a.txt", lines.joined(separator: "\n") + "\n")
        write("b.txt", "b\n")
        write("c.txt", "c\n")

        // No commit yet: staging and unstaging work without a HEAD.
        if let why = Git.stage(["a.txt"], in: repo) { return "stage before the first commit: \(why)" }
        guard CodeChanges.load(in: repo, branchPoint: false).staged.map(\.path) == ["a.txt"] else { return "staged file not listed before the first commit" }
        if let why = Git.unstage(["a.txt"], in: repo) { return "unstage before the first commit: \(why)" }
        guard CodeChanges.load(in: repo, branchPoint: false).staged.isEmpty else { return "unstage did not take it out of the index" }
        guard Git.stage(["a.txt", "b.txt", "c.txt"], in: repo) == nil, Git.commit("first", in: repo) == nil else { return "first commit" }

        // Two hunks in a.txt; stage only the first.
        var edited = lines
        edited[1] = "line 2 changed"
        edited[27] = "line 28 changed"
        write("a.txt", edited.joined(separator: "\n") + "\n")
        let list = CodeChanges.load(in: repo, branchPoint: false)
        guard let change = list.unstaged.first, list.unstaged.count == 1, change.added == 2, change.removed == 2 else { return "list of changes: \(list)" }
        let split = CodeChanges.hunks(of: change, in: repo)
        guard split.hunks.count == 2, split.hunks[0].firstChange == 2, split.hunks[1].firstChange == 28 else { return "hunks: \(split.hunks.map(\.firstChange))" }
        guard let first = CodeChanges.patch(split, 0), let second = CodeChanges.patch(split, 1), first.hasPrefix("diff --git"), first.hasSuffix("\n"),
              first.contains("line 2 changed"), !first.contains("line 28 changed") else { return "one-hunk patch is wrong" }
        if let why = Git.apply(first, cached: true, reverse: false, in: repo) { return "git apply --cached: \(why)" }
        let afterStage = CodeChanges.load(in: repo, branchPoint: false)
        let cached = Git.run(["diff", "--cached", "-U0"], in: repo).out
        guard afterStage.staged.first?.added == 1, afterStage.unstaged.first?.added == 1,
              cached.contains("+line 2 changed"), !cached.contains("line 28") else { return "exactly one hunk should be staged: \(cached)" }
        // Revert the other hunk in the files only: the staged one stays, and so does the line it changed.
        let rest = CodeChanges.hunks(of: afterStage.unstaged[0], in: repo)
        guard rest.hunks.count == 1, let patch = CodeChanges.patch(rest, 0), patch.contains("line 28 changed"), !second.isEmpty else { return "the second hunk was not left" }
        if let why = Git.apply(patch, cached: false, reverse: true, in: repo) { return "git apply -R: \(why)" }
        guard read("a.txt") == (lines.enumerated().map { $0.offset == 1 ? "line 2 changed" : $0.element }.joined(separator: "\n") + "\n") else { return "revert of a hunk changed something else" }
        guard CodeChanges.load(in: repo, branchPoint: false).unstaged.isEmpty else { return "reverted hunk is still listed" }
        // Unstage the staged hunk again: the file keeps its text.
        let staged = CodeChanges.load(in: repo, branchPoint: false).staged[0]
        guard let unstagePatch = CodeChanges.patch(CodeChanges.hunks(of: staged, in: repo), 0), Git.apply(unstagePatch, cached: true, reverse: true, in: repo) == nil,
              CodeChanges.load(in: repo, branchPoint: false).staged.isEmpty, read("a.txt").contains("line 2 changed") else { return "git apply --cached -R" }
        guard Git.discard("a.txt", in: repo) == nil, read("a.txt") == lines.joined(separator: "\n") + "\n" else { return "discard did not restore the file" }

        // A commit of staged files leaves the unstaged change alone.
        write("b.txt", "b two\n")
        write("c.txt", "c two\n")
        guard Git.stage(["b.txt"], in: repo) == nil, CodeChanges.commit("second\n\nwith a body", staging: nil, in: repo) == nil else { return "commit of staged files" }
        let after = CodeChanges.load(in: repo, branchPoint: false)
        guard after.staged.isEmpty, after.unstaged.map(\.path) == ["c.txt"], read("c.txt") == "c two\n" else { return "unstaged change after commit: \(after)" }
        let log = Git.run(["log", "-1", "--format=%B"], in: repo).out
        guard log == "second\n\nwith a body", Git.run(["show", "--stat", "--format=", "HEAD"], in: repo).out.contains("b.txt"),
              !Git.run(["show", "--stat", "--format=", "HEAD"], in: repo).out.contains("c.txt") else { return "commit message or content: \(log)" }

        // Nothing staged: stage all (changes and new files), then commit. A rename and a binary file are listed as such.
        write("new.txt", "one\ntwo\n")
        fm.createFile(atPath: repo + "/blob.bin", contents: Data([0, 1, 2, 0]))
        let before = CodeChanges.load(in: repo, branchPoint: false)
        guard before.untracked.map(\.path) == ["blob.bin", "new.txt"], before.untracked[0].binary, before.untracked[1].added == 2 else { return "untracked counts: \(before.untracked)" }
        if let why = CodeChanges.commit("third", staging: before, in: repo) { return "commit after stage all: \(why)" }
        guard CodeChanges.load(in: repo, branchPoint: false).all.isEmpty, Git.run(["ls-tree", "--name-only", "HEAD"], in: repo).out.contains("new.txt") else { return "stage all and commit left something behind" }
        Git.run(["mv", "new.txt", "moved.txt"], in: repo)
        let moved = CodeChanges.load(in: repo, branchPoint: false)
        guard moved.staged.count == 1, moved.staged[0].letter == "R", moved.staged[0].oldPath == "new.txt", moved.staged[0].path == "moved.txt", moved.staged[0].added == 0 else { return "rename listed as \(moved.staged)" }
        guard Git.unstage(["moved.txt", "new.txt"], in: repo) == nil, fm.fileExists(atPath: repo + "/moved.txt") else { return "unstaging a rename" }
        Git.run(["mv", "moved.txt", "new.txt"], in: repo)
        Git.run(["reset", "-q", "--hard"], in: repo)

        // The reason is git's own words, here from a hook.
        let hook = repo + "/.git/hooks/pre-commit"
        try? fm.createDirectory(atPath: repo + "/.git/hooks", withIntermediateDirectories: true)
        fm.createFile(atPath: hook, contents: Data("#!/bin/sh\necho 'no way' >&2\nexit 1\n".utf8), attributes: [.posixPermissions: 0o755])
        write("c.txt", "c three\n")
        Git.stage(["c.txt"], in: repo)
        guard let why = Git.commit("blocked", in: repo), why.contains("no way") else { return "a failing hook gave \(String(describing: Git.commit("blocked", in: repo)))" }
        try? fm.removeItem(atPath: hook)
        Git.run(["reset", "-q", "--hard"], in: repo)

        // Branch point: committed and uncommitted work of the branch, read only; main itself has no default branch of its own to leave.
        Git.run(["switch", "-q", "-c", "feature"], in: repo)
        write("f.txt", "f\n")
        Git.stage(["f.txt"], in: repo)
        guard Git.commit("on feature", in: repo) == nil else { return "commit on the branch" }
        Git.run(["switch", "-q", "main"], in: repo)
        write("a.txt", "main moved on\n")
        Git.stage(["a.txt"], in: repo)
        guard Git.commit("on main", in: repo) == nil else { return "commit on main" }
        Git.run(["switch", "-q", "feature"], in: repo)
        write("c.txt", "c four\n")
        guard let point = Git.branchPoint(in: repo), point.name == "main" else { return "branch point not found" }
        let branch = CodeChanges.load(in: repo, branchPoint: true)
        guard branch.branch.map(\.path) == ["c.txt", "f.txt"], branch.branch[1].letter == "A", branch.branch[1].added == 1, branch.staged.isEmpty,
              !branch.branch.contains(where: { $0.path == "a.txt" }) else { return "branch point list: \(branch.branch)" }
        let sides = CodeChanges.sides(of: branch.branch[0], in: repo, base: point.base)
        guard sides.left == .text("c two\n"), sides.right == .text("c four\n") else { return "branch point sides: \(sides)" }
        Git.run(["branch", "-q", "-m", "main", "trunk"], in: repo)
        guard CodeChanges.load(in: repo, branchPoint: true).note != nil else { return "no default branch should say so" }
        return nil
    }
}
