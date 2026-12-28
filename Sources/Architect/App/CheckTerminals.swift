import AppKit
import SwiftTerm

/// Terminals: the daemon protocol between old and new, what a new session starts, links, the pane model, names and
/// the sidebar's order.
extension Check {
    static func terminals(_ home: String) -> String? {
        if let problem = launchProtocol() { return "protocol: " + problem }
        if let problem = launched(home) { return "session: " + problem }
        if let problem = links(home) { return "links: " + problem }
        if let problem = MainActor.assumeIsolated({ paneModel() }) { return "panes: " + problem }
        if let problem = MainActor.assumeIsolated({ naming() }) { return "names: " + problem }
        if let problem = MainActor.assumeIsolated({ keys() }) { return "commands: " + problem }
        if let problem = MainActor.assumeIsolated({ order() }) { return "order: " + problem }
        return MainActor.assumeIsolated { comeBack(home) }.map { "coming back: " + $0 }
    }

    /// Runs when the check's own daemon is gone. The app is moved while its daemon runs, as an update does.
    static func outdatedDaemon(_ home: String) -> String? {
        let fm = FileManager.default, id = UUID().uuidString
        let app = home + "/Architect.app", moved = home + "/Architect-old.app", dir = "/Contents/MacOS"
        guard let exe = Bundle.main.executablePath,
              (try? fm.createDirectory(atPath: app + dir, withIntermediateDirectories: true)) != nil,
              (try? fm.copyItem(atPath: exe, toPath: app + dir + "/Architect")) != nil else { return "no copy of the app" }
        guard let old = startDaemon(app + dir + "/Architect") else { return "the copy's daemon did not start" }
        defer { DaemonClient.quit(); old.terminate(); old.waitUntilExit() }
        guard (try? fm.moveItem(atPath: app, toPath: moved)) != nil else { return "the copy did not move" }
        guard let conn = Attached(id: id, project: "check", cwd: "/tmp", cols: 80, rows: 24, onData: { _ in }, onClose: {}) else { return "attach failed" }
        defer { conn.close() }
        for _ in 0..<40 where DaemonClient.list()?.isEmpty != false { usleep(50_000) }
        guard DaemonClient.list()?.count == 1 else { return "no terminal" }
        let name = DaemonClient.replaceOutdated()
        guard name == "Architect-old" else { return "with a terminal: \(name ?? "nil"), runs \(DaemonClient.program() ?? "nil")" }
        guard old.isRunning, DaemonClient.list()?.count == 1 else { return "its terminal was ended" }
        DaemonClient.kill(id)
        guard DaemonClient.replaceOutdated() == nil else { return "not replaced without terminals" }
        for _ in 0..<60 where old.isRunning { usleep(50_000) }
        guard !old.isRunning else { return "the old daemon still runs" }
        guard DaemonClient.program()?.realPath == exe.realPath else { return "now runs \(DaemonClient.program() ?? "nothing")" }
        return DaemonClient.replaceOutdated() == nil && DaemonClient.list() != nil ? nil : "its own daemon counts as outdated"
    }

    /// After the daemon stopped, shells start again in their folders and panes, with their names and order; a pane
    /// Claude ran in waits for Resume. With the daemon still there, a terminal that ended stays gone.
    @MainActor private static func comeBack(_ home: String) -> String? {
        let sub = home + "/come-back/sub", a = UUID().uuidString, b = UUID().uuidString, c = UUID().uuidString
        try? FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: true)
        let project = Project(name: "back", path: home + "/come-back"), p = project.id, store = Store()
        // "true" stands in for claude: resuming types "true --resume <id>"
        let claude = ClaudeSession(id: UUID().uuidString, terminal: c, cwd: sub, command: "true", name: "Topic")
        store.projects.append(project)
        store.projects[store.projects.count - 1].claudeSessions = [claude]
        var mine: Project { store.projects.first { $0.id == p }! }
        var opened: [Terminals] = []
        func app(stopped: Bool) -> Terminals { let t = Terminals(); t.store = store; t.stopped = stopped; opened.append(t); return t }
        defer { for id in [a, b, c] { DaemonClient.kill(id) }; store.projects.removeAll { $0.id == p } }
        func list(_ ids: [String]) -> [SessionInfo] {
            ids.map { SessionInfo(id: $0, project: p.uuidString, cwd: project.path, title: $0 == c ? "claude" : "zsh", pid: 1, topic: nil,
                                  name: $0 == a ? "Mine" : nil, dir: $0 == a ? sub : nil, busy: $0 == c) }
        }
        func real(_ t: Terminals, until ok: ([SessionInfo]) -> Bool) -> Bool {
            (0..<100).contains { _ in
                usleep(50_000)
                let now = (DaemonClient.list() ?? []).filter { $0.project == p.uuidString }
                t.update(now)
                return ok(now)
            }
        }

        let before = app(stopped: false)
        before.update(list([a, b, c]))
        before.show(c, in: p); before.show(b, in: p, split: .right); before.show(a, in: p, split: .below)
        before.moveTerminal(c, to: a, in: p)
        before.update(list([a, b, c]))
        let shape = "r(\(c),s(\(b),\(a)))"
        guard before.layout(p)?.shape == shape else { return "the panes to keep: \(before.layout(p)?.shape ?? "none")" }

        let after = app(stopped: true)
        after.update([])
        guard after.layout(p)?.shape == shape, after.waiting(c, in: mine)?.id == claude.id, after.waiting(a, in: mine) == nil else { return "panes: \(after.layout(p)?.shape ?? "none")" }
        guard real(after, until: { now in
            now.count == 2 && now.contains { $0.id == a && $0.name == "Mine" && $0.dir?.hasSuffix("/come-back/sub") == true } && now.contains { $0.id == b }
        }) else { return "shells, folder or name: \(after.sessions)" }

        let quit = app(stopped: false)  // a plain quit: the daemon still runs, and Claude was not resumed yet
        guard real(quit, until: { $0.count == 2 }), quit.layout(p)?.shape == shape, quit.waiting(c, in: mine) != nil else { return "after a plain quit: \(quit.layout(p)?.shape ?? "none")" }
        guard quit.resume(claude, in: mine) == c, quit.waiting(c, in: mine) == nil, real(quit, until: { $0.count == 3 }),
              quit.layout(p)?.shape == shape, quit.focused == c, quit.sessions(of: p).map(\.id) == [c, a, b] else { return "resumed in its pane: \(quit.sessions(of: p).map(\.id))" }
        quit.update(list([a, c]))
        guard quit.layout(p)?.shape == "r(\(c),\(a))" else { return "a terminal that ended by itself: \(quit.layout(p)?.shape ?? "none")" }

        store.projects[store.projects.count - 1].claudeSessions = [claude]
        let forgotten = app(stopped: true)
        forgotten.update(list([a]))
        guard forgotten.paneIDs(p) == [c, a] else { return "Claude's pane: \(forgotten.paneIDs(p))" }
        forgotten.dismiss(claude)
        return forgotten.paneIDs(p) == [a] ? nil : "a forgotten session keeps its pane"
    }

    /// The attach request with and without the new fields, read by the daemon; list replies read by old and new apps.
    private static func launchProtocol() -> String? {
        let env = ["SHELL": "/bin/zsh", "PATH": "/usr/bin:/bin"]
        typealias Launch = Daemon.Launch
        func launch(_ req: [String: Any]) -> Launch {
            // through JSON, as over the socket
            let data = (try? JSONSerialization.data(withJSONObject: req)) ?? Data()
            return Launch((try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:], environment: env)
        }
        var today = Launch([:], environment: env)
        guard today.shell == "/bin/zsh", today.args == ["-l"], today.env.isEmpty else { return "an old request: \(today)" }
        guard Launch([:], environment: [:]).shell == "/bin/zsh" else { return "no SHELL" }
        let old = Attached.request(id: "i", project: "p", cwd: "/", cols: 80, rows: 24)
        guard Set(old.keys) == ["op", "id", "project", "cwd", "cols", "rows"], launch(old) == today else { return "a request without settings changed" }
        let new = Attached.request(id: "i", project: "p", cwd: "/", cols: 80, rows: 24, launch: ["shell": "sh", "args": ["-c", "x"], "env": ["A": "1"]])
        today.shell = "/bin/sh"; today.args = ["-c", "x"]; today.env = ["A": "1"]
        guard new["op"] as? String == "attach", new["id"] as? String == "i", launch(new) == today else { return "the new fields: \(launch(new))" }
        guard launch(["shell": " ", "args": "-l", "env": ["A": 1]]) == Launch([:], environment: env) else { return "wrong types are not ignored" }
        guard launch(["shell": "~/bin/x"]).shell == NSHomeDirectory() + "/bin/x" else { return "a shell under ~" }

        struct OldInfo: Decodable { let id, project, cwd, title: String; let pid: Int; let topic: String? }  // what an older app reads
        let oldReply = #"[{"id":"a","project":"p","cwd":"/c","title":"zsh","pid":1}]"#
        let newReply = #"[{"id":"a","project":"p","cwd":"/c","title":"vim","pid":1,"topic":"T","name":"N","dir":"/d","busy":true}]"#
        guard let fromOld = try? JSONDecoder().decode([SessionInfo].self, from: Data(oldReply.utf8)).first,
              fromOld.name == nil, fromOld.dir == nil, fromOld.busy == nil else { return "an older daemon's list" }
        guard let fromNew = try? JSONDecoder().decode([SessionInfo].self, from: Data(newReply.utf8)).first,
              fromNew.name == "N", fromNew.dir == "/d", fromNew.busy == true,
              (try? JSONDecoder().decode([OldInfo].self, from: Data(newReply.utf8)))?.first?.title == "vim" else { return "a newer daemon's list" }
        return MainActor.assumeIsolated {
            let t = Terminals()
            return t.isShell(fromOld) && !t.isShell(fromNew) && t.folder(fromOld) == "/c" && t.folder(fromNew) == "/d" ? nil : "shell in front, folder"
        }
    }

    /// Shell, arguments and environment reach a real session; the folder follows `cd`; busy; a name the daemon keeps.
    private static func launched(_ home: String) -> String? {
        func start(_ launch: [String: Any]) -> (String, Attached, () -> String)? {
            let id = UUID().uuidString, lock = NSLock()
            var output = [UInt8]()
            guard let conn = Attached(id: id, project: "check", cwd: home, cols: 80, rows: 24, launch: launch,
                                      onData: { lock.lock(); output += $0; lock.unlock() }, onClose: {}) else { return nil }
            return (id, conn, { lock.lock(); defer { lock.unlock() }; return String(decoding: output, as: UTF8.self) })
        }
        func info(_ id: String, until ok: (SessionInfo) -> Bool) -> SessionInfo? {
            var s: SessionInfo?
            for _ in 0..<100 where s.map(ok) != true { usleep(50_000); s = DaemonClient.list()?.first { $0.id == id } }
            return s
        }
        let script = "printf 'launch:%s:%s\\n' \"$1\" \"$ARCH_CHECK\"; sleep 5"
        guard let (one, conn1, output) = start(["shell": "sh", "args": ["-c", script, "sh", "arg ok"], "env": ["ARCH_CHECK": "env ok"]]) else { return "attach failed" }
        defer { DaemonClient.kill(one); conn1.close() }
        for _ in 0..<100 where !output().contains("launch:arg ok:env ok") { usleep(50_000) }
        guard output().contains("launch:arg ok:env ok") else { return "shell, arguments or environment did not arrive: \(output().suffix(120))" }

        let sub = home + "/folder-check/sub"
        try? FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: true)
        guard let (two, conn2, _) = start(["args": ["-l"]]) else { return "attach failed" }
        defer { DaemonClient.kill(two); conn2.close() }
        conn2.send(Array("cd '\(sub)'\n".utf8)[...])
        guard let moved = info(two, until: { $0.dir?.hasSuffix("/folder-check/sub") == true && $0.busy == false }) else { return "no session" }
        guard moved.dir?.hasSuffix("/folder-check/sub") == true, moved.busy == false else { return "folder \(moved.dir ?? "none"), busy \(String(describing: moved.busy))" }
        let shown = MainActor.assumeIsolated { () -> String in let t = Terminals(); t.update([moved]); return t.name(moved) }
        guard shown == "sub" else { return "a shell after cd is named \(shown)" }
        conn2.send(Array("sleep 4\n".utf8)[...])
        guard let busy = info(two, until: { $0.busy == true }), busy.title == "sleep" else { return "a running program is not busy" }

        guard DaemonClient.rename(two, " Mine "), let named = info(two, until: { $0.name != nil }), named.name == "Mine" else { return "the daemon did not keep the name" }
        let restarted = MainActor.assumeIsolated { () -> String in let t = Terminals(); t.update([named]); return t.name(named) }
        guard restarted == "Mine" else { return "a new app shows \(restarted), not the name" }
        guard DaemonClient.rename(two, ""), info(two, until: { $0.name == nil })?.name == nil else { return "an empty name did not clear it" }
        return nil
    }

    /// What SwiftTerm finds under the pointer, as a ⌘-click hands it over, and what that opens.
    private static func links(_ home: String) -> String? {
        let dir = home + "/links", fm = FileManager.default
        try? fm.createDirectory(atPath: dir + "/src", withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: dir + "/my dir", withIntermediateDirectories: true)
        fm.createFile(atPath: dir + "/src/a.swift", contents: Data("x\n".utf8))
        fm.createFile(atPath: dir + "/my dir/c.txt", contents: Data())
        final class Quiet: TerminalDelegate { func send(source: Terminal, data: ArraySlice<UInt8>) {} }
        let quiet = Quiet(), term = Terminal(delegate: quiet, options: TerminalOptions(cols: 200, rows: 4))
        func click(_ line: String, _ word: String) -> TerminalLink? {
            guard let at = line.range(of: word) else { return nil }
            let col = line.distance(from: line.startIndex, to: at.lowerBound)
            let found = term.terminalLock.withLock { () -> String? in
                term.feed(text: "\u{1b}[2J\u{1b}[H" + line)
                return term.link(at: .screen(Position(col: col, row: 0)), mode: .explicitAndImplicit)
            }
            return found.flatMap { TerminalLink.resolve($0, cwd: dir) }
        }
        let cases: [(String, String, TerminalLink?)] = [
            ("see https://example.com/a?b=1, then", "example", .web("https://example.com/a?b=1")),
            ("error: \(dir)/src/a.swift:12:3: bad", "a.swift", .file(dir + "/src/a.swift", line: 12, column: 3)),
            ("  src/a.swift:12 here", "src", .file(dir + "/src/a.swift", line: 12, column: nil)),
            ("open \"\(dir)/my dir/c.txt\" now", "c.txt", .file(dir + "/my dir/c.txt", line: nil, column: nil)),
            ("ls \(dir)/src done", "src", .folder(dir + "/src")),
            ("nothing to see here", "nothing", nil),
            ("missing /no/such/file.txt", "such", nil),
            ("run javascript:alert(1)", "alert", nil),
            ("at 12:30 today", "12", nil),
            ("\(dir)/src/a.swift:99x", "a.swift", nil),
        ]
        for (line, word, want) in cases where click(line, word) != want {
            return "\(line.replacingOccurrences(of: dir, with: "…")) at \(word): \(String(describing: click(line, word)))"
        }
        guard TerminalLink.resolve("file://\(dir)/my%20dir/c.txt", cwd: "/") == .file(dir + "/my dir/c.txt", line: nil, column: nil),
              TerminalLink.resolve("'src/a.swift:7'", cwd: dir) == .file(dir + "/src/a.swift", line: 7, column: nil),
              TerminalLink.resolve("\(dir)/src/a.swift is here", cwd: "/") == .file(dir + "/src/a.swift", line: nil, column: nil),
              TerminalLink.resolve("ssh://host", cwd: dir) == .web("ssh://host"), TerminalLink.resolve("vscode://x", cwd: dir) == nil,
              TerminalLink.osc7Folder("file://mac.local/Users/a/b%20c") == "/Users/a/b c", TerminalLink.osc7Folder("http://x/y") == nil
        else { return "link text alone" }
        return nil
    }

    /// Move to each edge, a 2×2 grid, a split inside a stack, sizes, neighbours by position, zoom and back, equalize,
    /// as `panes()` does for splits.
    @MainActor private static func paneModel() -> String? {
        let a = "a", b = "b", c = "c", d = "d"
        let start = PaneNode.leaf(a).inserting(b, at: a, .right).inserting(c, at: a, .bottom)
        guard start.shape == "r(s(a,c),b)" else { return "build: \(start.shape)" }
        guard start.moving(b, to: a, .top).shape == "s(b,a,c)", start.moving(b, to: c, .bottom).shape == "s(a,c,b)",
              start.moving(c, to: b, .left).shape == "r(a,c,b)", start.moving(a, to: b, .right).shape == "r(c,b,a)",
              start.moving(a, to: a, .left) == start, start.moving("x", to: a, .left) == start,
              start.inserting(d, at: "x", .left) == start else { return "move to an edge" }
        let left = start.moving(c, to: b, .left).frames(in: CGSize(width: 1000, height: 500), gap: 0)
        guard left[a]?.width == 500, left[c] == CGRect(x: 500, y: 0, width: 250, height: 500), left[b]?.minX == 750 else { return "a moved pane takes half: \(left)" }
        let top = start.moving(b, to: a, .top).frames(in: CGSize(width: 100, height: 1000), gap: 0)
        guard top[b]?.height == 250, top[a]?.minY == 250, top[c]?.height == 500 else { return "a pane moved on top takes half" }
        let gapped = start.frames(in: CGSize(width: 206, height: 106), gap: 6)
        guard gapped[a] == CGRect(x: 0, y: 0, width: 100, height: 50), gapped[c]?.minY == 56, gapped[b] == CGRect(x: 106, y: 0, width: 100, height: 106) else { return "gaps" }
        // A pane in a stack split sideways splits only that pane, as the drop's highlight shows.
        let inStack = start.inserting(d, at: c, .right)
        let sideways = inStack.frames(in: CGSize(width: 1000, height: 1000), gap: 0)
        guard inStack.shape == "r(s(a,r(c,d)),b)", sideways[a]?.width == 500, sideways[c] == CGRect(x: 0, y: 500, width: 250, height: 500),
              sideways[d] == CGRect(x: 250, y: 500, width: 250, height: 500) else { return "a split inside a stack: \(inStack.shape) \(sideways)" }
        let grid = start.inserting(d, at: b, .bottom), cells = grid.frames(in: CGSize(width: 1000, height: 1000), gap: 0)
        guard grid.shape == "r(s(a,c),s(b,d))", [a, b, c, d].allSatisfy({ cells[$0]?.size == CGSize(width: 500, height: 500) }),
              grid.gaps(in: CGSize(width: 1000, height: 1000), gap: 0).count == 3 else { return "2×2: \(grid.shape)" }
        guard grid.without(a)?.shape == "r(c,s(b,d))", grid.without(a)?.without(c)?.shape == "s(b,d)",
              PaneNode.leaf(a).without(a) == nil else { return "closing tidies: \(grid.without(a)?.shape ?? "nil")" }
        guard start.neighbour(of: c, .right) == b, start.neighbour(of: b, .left) == a, start.neighbour(of: a, .bottom) == c,
              start.neighbour(of: c, .top) == a, start.neighbour(of: a, .top) == nil, start.neighbour(of: b, .right) == nil else { return "neighbours" }
        guard start.next(after: c, by: 1) == b, start.next(after: b, by: 1) == a, start.next(after: a, by: -1) == b,
              PaneNode.leaf(a).next(after: a, by: 1) == nil else { return "next and previous" }
        guard PaneEdge.nearest(CGPoint(x: 5, y: 50), in: CGSize(width: 100, height: 100)) == .left,
              PaneEdge.nearest(CGPoint(x: 95, y: 40), in: CGSize(width: 100, height: 100)) == .right,
              PaneEdge.nearest(CGPoint(x: 50, y: 3), in: CGSize(width: 100, height: 100)) == .top,
              PaneEdge.nearest(CGPoint(x: 40, y: 90), in: CGSize(width: 100, height: 100)) == .bottom else { return "the edge a drop lands on" }

        let t = Terminals(), p = UUID()
        func new(_ place: Terminals.Place) -> String { t.newTerminal(in: p, place); return t.focused ?? "" }
        func shape() -> String { t.layout(p)?.shape ?? "" }
        let x = new(.here), y = new(.right), z = new(.below)
        guard shape() == "r(\(x),s(\(y),\(z)))" else { return "splits: \(shape())" }
        t.toggleZoom(p)
        guard t.zoomedPane(p) == z else { return "zoom" }
        t.toggleZoom(p)
        guard t.zoomedPane(p) == nil, t.focusedPane(p) == z else { return "back from zoom" }
        t.toggleZoom(p)
        t.focusPane(.left, in: p)
        guard t.focusedPane(p) == x, t.zoomedPane(p) == nil else { return "focusing another pane did not end the zoom" }
        t.focusPane(.right, in: p)
        guard t.focusedPane(p) == y else { return "focus right" }
        t.focusPane(.bottom, in: p)
        guard t.focusedPane(p) == z else { return "focus down" }
        t.focusPane(step: 1, in: p)
        guard t.focusedPane(p) == x else { return "focus next goes round" }
        let root = t.layout(p)!
        t.share(p, split: root.id, at: 0, 0.25)
        t.share(p, split: root.children[1].id, at: 0, 0.8)
        let shared = t.layout(p)!.frames(in: CGSize(width: 1000, height: 1000), gap: 0)
        guard shared[x]?.width == 250, abs((shared[y]?.height ?? 0) - 800) < 0.001 else { return "dividers: \(shared)" }
        t.equalize(p)
        let even = t.layout(p)!.frames(in: CGSize(width: 1000, height: 1000), gap: 0)
        guard even[x]?.width == 500, even[y]?.height == 500, even[z]?.height == 500 else { return "equalize: \(even)" }
        t.move(x, to: z, .bottom, in: p)
        guard shape() == "s(\(y),\(z),\(x))", t.focusedPane(p) == x else { return "drag a pane: \(shape())" }
        t.movePane(.top, in: p)
        guard shape() == "s(\(y),\(x),\(z))" else { return "move pane up: \(shape())" }
        t.move("not-a-terminal", to: x, .left, in: p)
        guard shape() == "s(\(y),\(x),\(z))" else { return "a drop of a terminal not in the project: \(shape())" }

        let prefs = Preferences.shared, q = UUID()
        prefs[.terminalNewPlacement] = "below"
        t.newTerminal(in: q); t.newTerminal(in: q)
        prefs.set(.terminalNewPlacement, nil)
        t.newTerminal(in: q)
        return t.paneIDs(q).count == 2 ? nil : "the placement setting: \(t.layout(q)?.shape ?? "")"
    }

    /// A name the owner gave wins; Claude's topic; a shell is named after its folder; other programs by their name.
    @MainActor private static func naming() -> String? {
        func name(_ custom: String?, _ title: String, _ topic: String?, _ folder: String, _ shell: Bool) -> String {
            Terminals.name(custom: custom, title: title, topic: topic, folder: folder, shell: shell, home: "/h")
        }
        let cases: [(String, String)] = [
            (name("Mine", "claude", "Topic", "/x", false), "Mine"), (name("Mine", "zsh", nil, "/x/src", true), "Mine"),
            (name(nil, "claude", "Fix the cart", "/x", false), "Fix the cart"), (name(nil, "claude", nil, "/x", false), "claude"),
            (name(nil, "zsh", nil, "/code/shop/src", true), "src"), (name(nil, "zsh", nil, "/h", true), "~"),
            (name(nil, "npm", nil, "/code/shop", false), "npm"), (name("", "zsh", nil, "/code/a", true), "a"),
        ]
        for (i, c) in cases.enumerated() where c.0 != c.1 { return "case \(i): \(c.0)" }
        return nil
    }

    /// Every terminal command is registered, its default shortcut reads, and key presses match it: arrows, Return, ⌘+.
    @MainActor private static func keys() -> String? {
        Terminals().registerCommands()
        let r = CommandRegistry.shared
        let ids = ["find", "clear", "textBigger", "textSmaller", "textReset", "zoom", "focusNext", "focusPrevious", "focusLeft", "focusRight",
                   "focusUp", "focusDown", "moveLeft", "moveRight", "moveUp", "moveDown", "equalize", "rename", "kill"].map { "terminal." + $0 }
        for id in ids {
            guard let c = r.command(id) else { return "\(id) is not registered" }
            if !["terminal.rename", "terminal.kill"].contains(id), c.shortcut.flatMap({ Shortcut($0.text) }) != c.shortcut || c.shortcut == nil { return "\(id) has no shortcut that reads back" }
        }
        func press(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                             characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        }
        func keys(_ id: String) -> Shortcut { r.shortcut(for: r.command(id)!)! }
        let arrow = "\u{F703}"  // what the right arrow key types
        guard Terminals.matches(keys("terminal.focusRight"), press(arrow, 124, [.command, .option, .numericPad, .function])),
              !Terminals.matches(keys("terminal.focusRight"), press(arrow, 124, [.command])),
              !Terminals.matches(keys("terminal.focusLeft"), press(arrow, 124, [.command, .option])),
              Terminals.matches(keys("terminal.moveRight"), press(arrow, 124, [.command, .option, .shift])),
              Terminals.matches(keys("terminal.zoom"), press("\r", 36, [.command, .shift])),
              !Terminals.matches(keys("terminal.zoom"), press("\r", 36, [.command])),
              Terminals.matches(keys("terminal.textBigger"), press("=", 24, [.command])),
              Terminals.matches(keys("terminal.textBigger"), press("+", 24, [.command, .shift])),
              Terminals.matches(keys("terminal.find"), press("f", 3, [.command])),
              !Terminals.matches(keys("terminal.find"), press("f", 3, [.command, .shift])),
              Terminals.matches(keys("terminal.focusNext"), press("]", 30, [.command])) else { return "a key press and its shortcut" }
        return nil
    }

    /// Terminals and projects dragged to a new place keep it, in a new app too.
    @MainActor private static func order() -> String? {
        let p = UUID()
        func list(_ ids: [String]) -> [SessionInfo] {
            let json = "[" + ids.map { #"{"id":"\#($0)","project":"\#(p.uuidString)","cwd":"/","title":"zsh","pid":1}"# }.joined(separator: ",") + "]"
            return (try? JSONDecoder().decode([SessionInfo].self, from: Data(json.utf8))) ?? []
        }
        let t = Terminals()
        t.update(list(["a", "b", "c"]))
        t.moveTerminal("c", to: "a", in: p)
        guard t.sessions(of: p).map(\.id) == ["c", "a", "b"] else { return "move up: \(t.sessions(of: p).map(\.id))" }
        t.moveTerminal("c", to: "b", in: p)
        t.moveTerminal("a", to: "b", in: p)
        guard t.sessions(of: p).map(\.id) == ["b", "a", "c"] else { return "move down: \(t.sessions(of: p).map(\.id))" }
        let again = Terminals()
        again.update(list(["a", "b", "c", "d"]))
        guard again.sessions(of: p).map(\.id) == ["b", "a", "c", "d"] else { return "not loaded: \(again.sessions(of: p).map(\.id))" }
        again.update(list(["b", "c"]))
        let third = Terminals()
        third.update(list(["c", "b", "e"]))
        guard third.order == ["b", "c"], third.sessions(of: p).map(\.id) == ["b", "c", "e"] else { return "ended terminals stay in the order" }

        let store = Store()
        let mine = ["o1", "o2", "o3"].map { Project(name: $0, path: "/nonexistent/" + $0) }
        store.projects += mine
        store.projects = store.projects.moving(mine[2].id, to: mine[0].id)
        let ids = Set(mine.map(\.id))  // by id: a saved project has gained its key and numbers
        let saved = Store().projects.filter { ids.contains($0.id) }.map(\.name)
        store.projects.removeAll { ids.contains($0.id) }
        return saved == ["o3", "o1", "o2"] ? nil : "projects: \(saved)"
    }
}

extension PaneNode {
    /// The tree in short, for the self-test: a pane is its id, a row "r(…)" and a stack "s(…)".
    var shape: String { pane ?? (row ? "r(" : "s(") + children.map(\.shape).joined(separator: ",") + ")" }
}
