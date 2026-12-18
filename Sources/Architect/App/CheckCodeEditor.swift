import Foundation

/// Self-test of the editor's search, git marks, Go to Line and preview tabs. The web view is not driven here:
/// what is checked is what feeds it and what the model keeps.
extension Check {
    static func codeSearch(_ home: String) -> String? {
        // git grep -z: path NUL line NUL text. grep --null: path NUL line:text.
        let git = CodeSearch.parse("a b:c.txt\u{0}12\u{0}let x = 1: // y\nsrc/m.swift\u{0}3\u{0}\n")
        guard git == [SearchHit(path: "a b:c.txt", line: 12, text: "let x = 1: // y"), SearchHit(path: "src/m.swift", line: 3, text: "")] else { return "git grep output parsed as \(git)" }
        let plain = CodeSearch.parse("./a b:c.txt\u{0}2:foo: bar\n./d/e 7:f.md\u{0}10:7:8\nBinary file x matches\n")
        guard plain == [SearchHit(path: "a b:c.txt", line: 2, text: "foo: bar"), SearchHit(path: "d/e 7:f.md", line: 10, text: "7:8")] else { return "grep output parsed as \(plain)" }
        guard CodeSearch.parse("").isEmpty, CodeSearch.parse("no nul here\n").isEmpty else { return "junk was taken for a hit" }
        let g = CodeSearch.grouped(git + plain)
        guard g.map(\.path) == ["a b:c.txt", "src/m.swift", "d/e 7:f.md"], g[0].hits.count == 2 else { return "grouping: \(g.map(\.path))" }
        let m = CodeSearch.matches("fo+", in: "Foo foo", caseSensitive: false, regex: true)
        guard m == [NSRange(location: 0, length: 3), NSRange(location: 4, length: 3)],
              CodeSearch.matches("a.b", in: "axb a.b", caseSensitive: true, regex: false) == [NSRange(location: 4, length: 3)],
              CodeSearch.matches("(", in: "(", caseSensitive: true, regex: true).isEmpty else { return "match ranges" }

        // The real thing: in a repository (tracked, untracked, ignored) and in a plain folder.
        let fm = FileManager.default, repo = home + "/grep-repo", plainDir = home + "/grep-plain"
        for d in [repo, plainDir] {
            try? fm.createDirectory(atPath: d + "/sub", withIntermediateDirectories: true)
            fm.createFile(atPath: d + "/a b:c.txt", contents: Data("one needle\ntwo\n".utf8))
            fm.createFile(atPath: d + "/sub/n.txt", contents: Data("NEEDLE here\n".utf8))
        }
        Git.run(["init", "-q"], in: repo)
        fm.createFile(atPath: repo + "/.gitignore", contents: Data("ignored.txt\n".utf8))
        fm.createFile(atPath: repo + "/ignored.txt", contents: Data("needle\n".utf8))
        Git.run(["add", "a b:c.txt", ".gitignore"], in: repo)  // sub/n.txt stays untracked
        for (dir, name) in [(repo, "repository"), (plainDir, "plain folder")] {
            let r = CodeSearch.run("needle", in: dir, caseSensitive: false, regex: false, job: GrepJob())
            guard Set(r.hits.map(\.id)) == ["a b:c.txt:1", "sub/n.txt:1"], !r.capped else { return "search in a \(name) found \(r.hits.map(\.id))" }
            let s = CodeSearch.run("needle", in: dir, caseSensitive: true, regex: false, job: GrepJob())
            guard s.hits.map(\.id) == ["a b:c.txt:1"] else { return "case sensitive search in a \(name) found \(s.hits.map(\.id))" }
            guard CodeSearch.run("(", in: dir, caseSensitive: true, regex: true, job: GrepJob()).error != nil else { return "a bad pattern gave no error in a \(name)" }
            guard CodeSearch.run("nothing-like-this", in: dir, caseSensitive: true, regex: true, job: GrepJob()).error == nil else { return "no match is not an error" }
        }
        let many = home + "/grep-many"
        try? fm.createDirectory(atPath: many, withIntermediateDirectories: true)
        fm.createFile(atPath: many + "/big.txt", contents: Data(String(repeating: "x\n", count: 5_000).utf8))
        let capped = CodeSearch.run("x", in: many, caseSensitive: true, regex: false, job: GrepJob())
        guard capped.capped, capped.hits.count == CodeSearch.cap else { return "cap: \(capped.hits.count) hits, capped \(capped.capped)" }
        return nil
    }

    static func codeGit(_ home: String) -> String? {
        typealias H = Git.Hunk
        let diff = """
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -3,0 +4,2 @@ ctx
        +x
        +y
        @@ -10 +12 @@
        -a
        +b
        @@ -20,3 +22,4 @@
        @@ -30,2 +31,0 @@
        @@ -1,2 +0,0 @@
        """
        let want = [H(kind: .added, line: 4, count: 2), H(kind: .changed, line: 12, count: 1), H(kind: .changed, line: 22, count: 4),
                    H(kind: .removed, line: 31, count: 2), H(kind: .removed, line: 1, count: 2, top: true)]
        let got = Git.parseHunks(diff)
        guard got == want else { return "hunks parsed as \(got)" }
        // removed from the end of a 8-line file: drawn under line 8
        guard Git.parseHunks("@@ -9,3 +8,0 @@") == [H(kind: .removed, line: 8, count: 3)], Git.parseHunks("").isEmpty else { return "removed at the end" }

        let fm = FileManager.default, repo = home + "/hunk-repo"
        try? fm.createDirectory(atPath: repo, withIntermediateDirectories: true)
        let f = repo + "/a b.txt"
        fm.createFile(atPath: f, contents: Data("1\n2\n3\n4\n5\n".utf8))
        Git.run(["init", "-q"], in: repo)
        Git.run(["add", "."], in: repo)
        Git.run(["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "first"], in: repo)
        guard Git.hunks(of: f, in: repo).isEmpty else { return "an unchanged file has hunks" }
        fm.createFile(atPath: f, contents: Data("1\ntwo\n3\n5\n6\n".utf8))
        let h = Git.hunks(of: f, in: repo)
        guard h.contains(where: { $0.kind == .changed && $0.line == 2 }), h.contains(where: { $0.kind == .removed }), h.contains(where: { $0.kind == .added && $0.line == 5 }) else { return "real diff gave \(h)" }
        guard Git.headText(of: f, in: repo) == "1\n2\n3\n4\n5\n" else { return "HEAD text" }
        guard Git.headText(of: repo + "/nope.txt", in: repo) == nil else { return "HEAD text of an unknown file" }
        guard Git.revert(f, in: repo) == nil, fm.contents(atPath: f).map({ String(decoding: $0, as: UTF8.self) }) == "1\n2\n3\n4\n5\n" else { return "revert" }
        return nil
    }

    static func codeLocation() -> String? {
        let ok: [(String, Int, Int)] = [("12", 12, 1), ("12:5", 12, 5), (" 3 : 4 ", 3, 4), ("1", 1, 1)]
        for (text, line, col) in ok where CodeFiles.parseLocation(text).map({ $0 == (line, col) }) != true { return "\(text) was not \(line):\(col)" }
        for bad in ["", " ", "abc", "0", "-3", "1:2:3", "1:x", "1:0", ":5", "12:", "1.5", "0:1"] where CodeFiles.parseLocation(bad) != nil { return "accepted \(bad.debugDescription)" }
        return nil
    }

    @MainActor static func previewTabs(_ home: String) -> String? {
        typealias S = CodeModel.State
        var s = S()
        guard s.place("a", preview: true) == nil, s.open == ["a"], s.preview == "a" else { return "first preview" }
        guard s.place("b", preview: true) == "a", s.open == ["a", "b"], s.preview == "b" else { return "next preview does not replace: \(s.open)" }
        s.open.removeAll { $0 == "a" }
        guard s.place("c", preview: false) == nil, s.place("d", preview: true) == "b" else { return "a permanent tab was replaced" }
        s.open.removeAll { $0 == "b" }
        guard s.open == ["d", "c"], s.place("d", preview: true) == nil, s.preview == "d" else { return "the same preview again" }
        guard s.place("c", preview: true) == nil, s.preview == "d" else { return "previewing a permanent tab changed something" }
        guard s.place("d", preview: false) == nil, s.preview == nil else { return "opening for real did not keep it" }
        s.move("c", onto: "e"); guard s.open == ["d", "c"] else { return "moved onto an unknown tab" }
        _ = s.place("e", preview: false)
        s.move("c", onto: "e"); guard s.open == ["d", "e", "c"] else { return "move right: \(s.open)" }
        s.move("c", onto: "d"); guard s.open == ["c", "d", "e"] else { return "move left: \(s.open)" }

        // On the model: replace, promote on a double click, promote on an edit.
        let fm = FileManager.default, root = home + "/preview", code = CodeModel()
        try? fm.createDirectory(atPath: root, withIntermediateDirectories: true)
        for n in ["a", "b", "c", "d"] { fm.createFile(atPath: root + "/\(n).txt", contents: Data(n.utf8)) }
        func p(_ n: String) -> String { root + "/\(n).txt" }
        func spin(_ done: () -> Bool) -> Bool {
            for _ in 0..<600 where !done() { autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) } }
            return done()
        }
        code.open(p("a"), in: root, preview: true)
        code.open(p("b"), in: root, preview: true)
        guard code.state(root).open == [p("b")], code.state(root).active == p("b"), code.state(root).preview == p("b") else { return "model: preview replaced? \(code.state(root))" }
        code.keep(p("b"), in: root)
        code.open(p("c"), in: root, preview: true)
        guard code.state(root).open == [p("b"), p("c")], code.state(root).preview == p("c") else { return "model: after a double click \(code.state(root))" }
        guard spin({ code.files[p("c")] != nil }) else { return "file was not read" }
        code.editor.onDirty(p("c"), true)
        guard code.state(root).preview == nil else { return "model: an edit did not keep the tab" }
        code.open(p("d"), in: root, preview: true)
        guard code.state(root).open == [p("b"), p("c"), p("d")] else { return "model: \(code.state(root).open)" }
        code.moveTab(p("d"), onto: p("b"), in: root)
        guard code.state(root).open == [p("d"), p("b"), p("c")] else { return "model: moveTab \(code.state(root).open)" }
        return nil
    }
}
