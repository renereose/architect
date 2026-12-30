import AppKit
import WebKit

/// `Architect --check`: self-test in a throwaway ARCHITECT_HOME with its own daemon and hook server.
enum Check {
    // Trimmed from real Claude Code 2.1.347 payloads (TaskCreate, TaskUpdate); __CWD__ is filled in at run time.
    // TodoWrite and ExitPlanMode are synthetic, built from the hooks documentation.
    static func payload(_ tool: String, _ input: String, _ response: String = "{}", session: String = "ba51e5ad-2780-4ee7-a86b-08fd54a4b32f", cwd: String) -> [String: Any] {
        let json = #"{"session_id":"\#(session)","cwd":"\#(cwd)","hook_event_name":"PostToolUse","tool_name":"\#(tool)","tool_input":\#(input),"tool_response":\#(response)}"#
        return (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
    }

    static func run() -> Never {
        var home = Array("/tmp/arch-XXXXXX".utf8CString)
        guard mkdtemp(&home) != nil else { print("FAIL: no temp dir"); exit(1) }
        let homePath = String(cString: home)
        setenv("ARCHITECT_HOME", homePath, 1)  // before anything reads supportDir
        var failed = false
        func report(_ name: String, _ problem: String?) {
            print(problem == nil ? "PASS: \(name)" : "FAIL: \(name): \(problem!)")
            if problem != nil { failed = true }
        }
        if pcApp != nil {
            report("remote: pairs with a real Windows app, shows and drives it, reaches its servers, goes on after a lost connection", MainActor.assumeIsolated { remote(homePath) })
            try? FileManager.default.removeItem(atPath: homePath)
            exit(failed ? 1 : 0)
        }
        let daemon = startDaemon()
        report("terminal: attached, got check-42, title listed, busy while a program runs, killed, session gone", daemon == nil ? "daemon did not start" : terminal())
        report("status: Claude works or rests by its title, waits or finished by its hooks, the most urgent per project; sessions remembered and offered for resuming", daemon == nil ? "daemon did not start" : MainActor.assumeIsolated { status(homePath) })
        report("terminal: window titles found in split output, other sequences skipped", titles())
        report("terminal: Claude Code dialogs found in its output", prompts())
        report("parser: tasks land in inbox, no duplicates, completed moves to done", parser(homePath))
        report("installer: install twice, unrelated content kept, uninstall restores", installer(homePath))
        report("hook command: payload reaches the server, fast, silent, exit 0 without app", hookCommand(homePath))
        report("work status: hooks to statuses per terminal id, roll-up, board at session start, hook upgrade", workStatus(homePath))
        report("projects: an unreadable file is kept, rename and order are saved, what Send to dev asks and starts", projects())
        report("git: state, recent commits, switch, refusal on uncommitted changes, worktree", git(homePath))
        report("changes: numstat and status parsers, one-hunk patches staged and reverted, commits, stage all, branch point", changes(homePath))
        report("mcp: handshake, tool list, add/list/update task, propose decision, errors", mcp(homePath))
        report("code: status parser (M, ?, D, rename, spaces, subfolder), quick-open ranking", code())
        report("code editor: search output parsers and real searches, git hunks and HEAD, go to line, preview and reordered tabs",
               codeSearch(homePath) ?? codeGit(homePath) ?? codeLocation() ?? MainActor.assumeIsolated { previewTabs(homePath) })
        report("code: saving keeps mode, link, byte order mark; refuses over a changed, deleted or read-only file", saving(homePath))
        report("code: new, rename and trash never replace a file, an open file keeps its unsaved edits under a new name", MainActor.assumeIsolated { fileActions(homePath) })
        report("panes: a new terminal takes the focused pane's place, splits go right and down, closing leaves the rest", MainActor.assumeIsolated { panes() })
        report("disk: sizes, labels, enc, docker claiming, folder scan, trash guard", disk(homePath))
        report("runs: title, tokens once per message id, model, subagent brief/result/name", runs(homePath))
        report("skills: frontmatter, names, edges by list and mention, no self edge", skills(homePath))
        report("runtime: ps, lsof and docker parsers, host ports, descendants, container filter", runtime())
        report("architecture: decode, load, layers with a cycle, status by port, match, command", architecture(homePath))
        report("architecture labels: no two edge labels overlap in the demo graph", archLabels())
        report("browser: address normalising, port, task title, tabs open, close and free their web view", browser())
        report("chromium: detection, port file, profile folder, command line, protocol messages as console lines", chromium(homePath))
        report("drop: escaping, own path kept, copies of temporary, odd-named and HEIC images", drop(homePath))
        report("settings: themes complete and readable, custom ones and choices survive a restart, a broken file is kept aside", themes(homePath))
        report("commands: shortcut text round trip, unique ids, overrides, palette filter, old ids present", commands())
        report("board: order, move at an index, old and new JSON, filter, multi move, preview cut", board())
        report("task model: 0.2.0 file, ids and keys, triage, blocked with a loop, sub-tasks, activity, MCP arguments and errors", taskModel(homePath))
        report("cycles: rollover and its record, upcoming cycles with cooldown, active cycle, Start cycle, progress, MCP arguments, old file",
               MainActor.assumeIsolated { cycles(homePath) })
        report("task views: groups and order, two levels and keys through them, filters, completed window, saved views and an old file, keys as commands", taskViews())
        report("task blocks: lists, headings, quotes and fenced code split from a description", taskBlocks())
        report("storage catalog: known caches and unknown big cache folders found in a fake home", storageCatalog())
        report("storage scans: build folders, versions, Claude leftovers and the removal checks in a fake home", storageScans())
        report("settings schema: defaults, only changes written, unknown keys kept, bad values reported, project overrides, hand edits", settingsSchema(homePath))
        report("updates: versions, release parsing, skip, once a day", updates())
        report("what's new: changelog sections, links, versions shown after an update", whatsNew())
        report("editor settings: options mapping, autosave rules, trim and final newline, size limit, hidden folders, named keys, code commands", codeSettings(homePath))
        report("settings window: row controls, changes and project overrides, search, shortcut conflicts into the registry and menus, theme files, wizard steps", settingsWindow(homePath))
        report("terminals: old and new protocol, shell/args/env, folder, busy, names, links, pane moves, zoom, focus, order, coming back after the daemon stopped",
               daemon == nil ? "daemon did not start" : terminals(homePath))
        report("plugins: manifest, file parsers, sample, trust, grants, layers, turning off, URL and remove guards, install and update from git",
               MainActor.assumeIsolated { plugins(homePath) })
        report("plugin panels: tab and card lists, panels, scheme refusals, every bridge call with and without its permission, update grants, index, a web view without network",
               MainActor.assumeIsolated { pluginPanels(homePath) })
        report("remote: keys of other computers' projects, what a page says of them, the helper", MainActor.assumeIsolated { remote(homePath) })
        report("settings read in one place: the startup tab, and which notices are wanted", wiredSettings())
        report("appearance: text size scales the type, density the spacing and heights, tab names and overflow in the tab bar, Overview columns at any width, reduce motion stops animation", MainActor.assumeIsolated { tokens() })
        report("quit: daemon exits, its terminals end, socket removed", daemon.map(quit) ?? "daemon did not start")
        daemon?.terminate()
        daemon?.waitUntilExit()
        report("outdated daemon: one from another copy of the app stays while it has terminals, then is replaced", outdatedDaemon(homePath))
        try? FileManager.default.removeItem(atPath: homePath)
        exit(failed ? 1 : 0)
    }

    private static func drop(_ home: String) -> String? {
        guard DropFiles.escape("/a b/it's (1).png") == #"/a\ b/it\'s\ \(1\).png"#, DropFiles.escape("/ä/x-1_2.png") == "/ä/x-1_2.png" else { return "escape" }
        // Escaped, a path is one shell word that reads back as itself.
        let odd = "/a;b&$(c)`d`\"e\"*?.png", p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", "printf %s " + DropFiles.escape(odd)]; p.standardOutput = out
        guard (try? p.run()) != nil, String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == odd else { return "shell reads the escaped path differently" }
        let pixel = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        func file(_ dir: String, _ name: String, _ type: NSBitmapImageRep.FileType) -> URL {
            let u = URL(fileURLWithPath: dir).appendingPathComponent(name)
            try? pixel.representation(using: type, properties: [:])?.write(to: u)
            return u
        }
        let png = file(home, "a.png", .png), tiff = file(home, "a.tiff", .tiff), bad = file(home, "a\u{1b}[201~\nrm.png", .png)
        let temp = file(NSTemporaryDirectory(), "arch-check-\(getpid()).png", .png)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard DropFiles.usable(png, claude: true) == png.resolvingSymlinksInPath().path else { return "own path not kept" }
        guard DropFiles.usable(tiff, claude: false)?.hasSuffix("a.tiff") == true, DropFiles.usable(tiff, claude: true)?.hasSuffix(".png") == true else { return "tiff" }
        for u in [temp, bad] {
            guard let copy = DropFiles.usable(u, claude: true), copy.contains("architect-drops"), !copy.contains("\u{1b}"),
                  FileManager.default.contents(atPath: copy) == FileManager.default.contents(atPath: u.path) else { return "no copy of \(u.lastPathComponent)" }
        }
        return nil
    }

    private static func browser() -> String? {
        let cases: [(String, String?)] = [("localhost:3000", "http://localhost:3000"), ("5173", "http://localhost:5173"),
            ("127.0.0.1:8080/x", "http://127.0.0.1:8080/x"), ("example.com/a", "https://example.com/a"), ("https://x.dev", "https://x.dev"),
            ("http://a.b", "http://a.b"), ("  ", nil), ("file:///tmp/a.html", "file:///tmp/a.html")]
        for (i, want) in cases where BrowserScan.normalize(i)?.absoluteString != want { return "normalize \(i)" }
        guard BrowserScan.port(of: URL(string: "http://localhost:3000/a")) == 3000, BrowserScan.port(of: URL(string: "https://x.dev")) == nil, BrowserScan.port(of: nil) == nil else { return "port" }
        guard BrowserScan.taskTitle("TypeError: x\n  at foo") == "Fix: TypeError: x" else { return "title multi-line" }
        guard BrowserScan.taskTitle("a   b \t c") == "Fix: a b c" else { return "title whitespace" }
        guard BrowserScan.taskTitle(String(repeating: "x", count: 200)).count == 85 else { return "title long" }
        let local = URL(string: "http://localhost:3000/a")
        guard BrowserScan.tabName(title: "T", url: local) == "T", BrowserScan.tabName(title: "", url: local) == "localhost:3000", BrowserScan.tabName(title: "", url: nil) == "New Tab",
            BrowserScan.tabName(title: "", url: URL(string: "file:///tmp/a.html")) == "a.html", BrowserScan.tabName(title: "", url: URL(string: "about:blank")) == "about:blank" else { return "tab name" }
        return MainActor.assumeIsolated { browserTabs() }
    }

    @MainActor private static func browserTabs() -> String? {
        let model = BrowserModel(store: { _ in .nonPersistent() }), id = UUID()
        func pages() -> [BrowserPage] { model.tabs(of: id).pages }
        func spin(_ done: () -> Bool) { for _ in 0..<400 where !done() { autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) } } }
        guard !model.closeActive(in: id), pages().count == 1 else { return "a single blank tab was closed" }
        weak var view: WKWebView?
        weak var page: BrowserPage?
        autoreleasepool {
            let p = model.newTab(in: id)
            view = p.view; page = p
            p.view?.loadHTMLString("<title>Two</title><script>console.log('hi')</script>", baseURL: nil)
            spin { p.title == "Two" && !p.log.isEmpty }
        }
        guard page?.title == "Two", page?.log.first?.text == "hi" else { return "page did not load" }
        autoreleasepool { _ = model.newTab(in: id); model.activate(pages()[1], in: id) }
        let third = pages()[2].id
        autoreleasepool { model.close(pages()[1], in: id) }
        guard pages().count == 2, model.page(for: id).id == third else { return "neighbour did not take over" }
        spin { view == nil && page == nil }
        guard view == nil, page == nil else { return "closed tab still holds its web view" }
        autoreleasepool { for p in pages() { model.close(p, in: id) } }
        return pages().count == 1 && pages()[0].url == nil ? nil : "no blank tab left after the last"
    }

    private static func architecture(_ home: String) -> String? {
        let fm = FileManager.default, root = home + "/arch-check"
        try? fm.createDirectory(atPath: root + "/.architect", withIntermediateDirectories: true)
        guard ArchScan.load(root) == nil else { return "missing file should be nil" }
        let path = root + "/.architect/architecture.json"
        fm.createFile(atPath: path, contents: Data("{oops".utf8))
        guard case .failure(let m)? = ArchScan.load(root), m.text.hasPrefix("architecture.json could not be read: ") else { return "broken file" }
        let json = #"{"extra":1,"nodes":[{"id":"web","name":"Web","match":"vite","port":8767,"x":1},{"id":"api"},{"id":"db"},{"id":"queue"},{"id":"worker"}],"edges":[{"from":"web","to":"api","label":"HTTPS"},{"from":"api","to":"db"},{"from":"api","to":"queue"},{"from":"queue","to":"worker"},{"from":"worker","to":"db"},{"from":"api","to":"ghost"}]}"#
        fm.createFile(atPath: path, contents: Data(json.utf8))
        guard case .success(let f)? = ArchScan.load(root), f.nodes.count == 5, f.nodes[1].name == nil, f.edges?.count == 6 else { return "good file" }
        let l = ArchScan.layers(f)
        guard l == [["web"], ["api"], ["queue"], ["worker"], ["db"]] else { return "layers \(l)" }
        let cyc = ArchFile(nodes: [ArchNode(id: "a"), ArchNode(id: "b")], edges: [ArchEdge(from: "a", to: "b"), ArchEdge(from: "b", to: "a")])
        guard Array(ArchScan.layers(cyc).joined()).sorted() == ["a", "b"] else { return "cycle \(ArchScan.layers(cyc))" }
        func card(_ o: RuntimeCard.Origin, _ name: String, _ cmd: String = "", _ ports: [Int] = []) -> RuntimeCard {
            RuntimeCard(id: name + cmd, origin: o, name: name, command: cmd, meta: "", ports: ports, pid: nil, container: nil, session: nil)
        }
        let n = ArchNode(id: "api", match: "uvicorn", port: 8080)
        guard ArchScan.status(n, [card(.local, "x", "", [8080])])?.name == "x" else { return "by port" }
        guard ArchScan.status(ArchNode(id: "zzz", match: "API"), [card(.docker, "api")])?.name == "api" else { return "by match" }
        guard ArchScan.status(n, [card(.terminal, "py", "python -m uvicorn app")])?.name == "py" else { return "by command" }
        guard ArchScan.status(n, [card(.docker, "other", "node")]) == nil else { return "none" }
        guard ArchScan.status(ArchNode(id: "db"), [card(.stopped, "db"), card(.docker, "DB")])?.origin == .docker else { return "running preferred" }
        return nil
    }

    private static func runtime() -> String? {
        let ps = RuntimeScan.parsePs("  10     1 /bin/zsh -l\n 11 10 /usr/bin/python3 -m http.server 8765\nbad\n")
        guard ps.count == 2, ps[1].pid == 11, ps[1].ppid == 10, ps[1].args == "/usr/bin/python3 -m http.server 8765" else { return "ps \(ps)" }
        let l = RuntimeScan.parseListen("p5\nf3\nn*:5173\nf4\nn127.0.0.1:8080\nf5\nn*:5173\np6\nf3\nn[::1]:3000\n")
        guard l[5] == [5173, 8080], l[6] == [3000], l.count == 2 else { return "listen \(l)" }
        guard RuntimeScan.parseCwd("p5\nn/a b/c\np6\nn/d\n") == [5: "/a b/c", 6: "/d"] else { return "cwd" }
        let hp = RuntimeScan.hostPorts("127.0.0.1:1025->1025/tcp, 0.0.0.0:5432->5432/tcp, [::]:5432->5432/tcp, 6379/tcp")
        guard hp == [1025, 5432] else { return "hostPorts \(hp)" }
        let t: [RuntimeScan.Proc] = [(1, 0, "a"), (2, 1, "b"), (3, 2, "c"), (4, 0, "d")]
        guard Set(RuntimeScan.descendants(of: 1, in: t)) == [2, 3] else { return "descendants" }
        func j(_ id: String, _ st: String, _ lab: String) -> String {
            #"{"ID":"\#(id)","Names":"n-\#(id)","State":"\#(st)","Status":"s","Ports":"80->80/tcp","Labels":"\#(lab)"}"#
        }
        let out = [j("a", "running", "com.docker.compose.project.working_dir=/p/x,com.docker.compose.service=web"),
                   j("b", "exited", "com.docker.compose.project.working_dir=/p"), j("c", "running", "com.docker.compose.project.working_dir=/other")].joined(separator: "\n")
        let c = RuntimeScan.containers(out, roots: ["/p"])
        guard c.count == 2, c[0].name == "web", c[0].origin == .docker, c[1].origin == .stopped, c[1].name == "n-b", c[0].ports == [80] else { return "containers \(c)" }
        return nil
    }

    private static func skills(_ home: String) -> String? {
        let root = home + "/skills-check", c = root + "/.claude", fm = FileManager.default
        for d in ["commands/git", "agents", "skills/repo-map"] { try? fm.createDirectory(atPath: c + "/" + d, withIntermediateDirectories: true) }
        func w(_ p: String, _ t: String) { fm.createFile(atPath: c + "/" + p, contents: Data(t.utf8)) }
        w("commands/git/sync.md", "Run /work then the reviewer.\n")
        w("commands/work.md", "Use the planner agent.\n")
        w("agents/p.md", "---\nname: \"planner\"\ndescription: >\n  Plans\n  things\nmodel: opus\nskills: [repo-map, x]\ntools:\n  - Read\n  - Grep\n---\nI am planner and see planners.\n")
        w("agents/reviewer.md", "---\nskills: a, repo-map\n---\nAsk `planner` for help. Not re-planner.\n")
        w("skills/repo-map/SKILL.md", "---\ndescription: Maps\n---\nbody\n")
        let f = ClaudeScan.frontmatter(try! String(contentsOfFile: c + "/agents/p.md", encoding: .utf8))
        guard f.fields["name"] == "planner", f.fields["description"] == "Plans things", f.lists["skills"] == ["repo-map", "x"],
              f.lists["tools"] == ["Read", "Grep"], f.body.contains("I am planner") else { return "frontmatter: \(f)" }
        let items = ClaudeScan.scan(root), by = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        guard items.map(\.id) == ["command:/git:sync", "command:/work", "agent:planner", "agent:reviewer", "skill:repo-map"] else { return "names: \(items.map(\.id))" }
        guard by["agent:planner"]!.uses == ["skill:repo-map"] else { return "planner uses \(by["agent:planner"]!.uses)" }
        guard by["agent:reviewer"]!.uses == ["agent:planner", "skill:repo-map"] else { return "reviewer uses \(by["agent:reviewer"]!.uses)" }
        guard by["command:/git:sync"]!.uses == ["command:/work", "agent:reviewer"] else { return "sync uses \(by["command:/git:sync"]!.uses)" }
        guard by["command:/work"]!.uses == ["agent:planner"], by["agent:planner"]!.usedBy == ["command:/work", "agent:reviewer"] else { return "work/usedBy" }
        guard !ClaudeScan.mentions("planner", in: "re-planner planners") else { return "mention" }
        return nil
    }

    private static func runs(_ home: String) -> String? {
        let dir = home + "/runs-check", fm = FileManager.default
        try? fm.createDirectory(atPath: dir + "/s1/subagents", withIntermediateDirectories: true)
        func usage(_ i: Int, _ o: Int) -> String { #""usage":{"input_tokens":\#(i),"output_tokens":\#(o),"cache_creation_input_tokens":5,"cache_read_input_tokens":7}"# }
        let main = [
            #"{"type":"ai-title","aiTitle":"Fix the thing"}"#,
            #"{"type":"user","timestamp":"2026-01-01T10:00:00.000Z","message":{"role":"user","content":"Please fix it"}}"#,
            #"{"type":"assistant","timestamp":"2026-01-01T10:00:05.000Z","message":{"id":"m1","model":"claude-sonnet-5-5",\#(usage(100, 10)),"content":[{"type":"text","text":"On it"}]}}"#,
            #"{"type":"assistant","timestamp":"2026-01-01T10:00:06.000Z","message":{"id":"m1","model":"claude-sonnet-5-5",\#(usage(100, 20)),"content":[{"type":"tool_use","id":"t1","name":"Task","input":{}}]}}"#,
            #"{"type":"assistant","timestamp":"2026-01-01T10:01:00.000Z","message":{"id":"m2","model":"claude-sonnet-5-5",\#(usage(50, 5)),"content":[{"type":"text","text":"All done"}]}}"#,
        ].joined(separator: "\n")
        let sub = [
            #"{"type":"user","timestamp":"2026-01-01T10:00:10.000Z","message":{"role":"user","content":"Build the viewer"}}"#,
            #"{"type":"assistant","timestamp":"2026-01-01T10:00:50.000Z","message":{"id":"a1","model":"claude-fable-5-2",\#(usage(10, 3)),"content":[{"type":"text","text":"Viewer built"}]}}"#,
        ].joined(separator: "\n")
        fm.createFile(atPath: dir + "/s1.jsonl", contents: Data(main.utf8))
        fm.createFile(atPath: dir + "/s1/subagents/agent-x1.jsonl", contents: Data(sub.utf8))
        fm.createFile(atPath: dir + "/s1/subagents/agent-x1.meta.json", contents: Data(#"{"agentType":"general-purpose","description":"Build viewer","finished":true}"#.utf8))
        let r = RunsScan.parse(file: dir + "/s1.jsonl")
        guard r.title == "Fix the thing" else { return "title: \(r.title)" }
        guard r.main.input == 150, r.main.output == 25, r.main.cacheWrite == 10, r.main.cacheRead == 14 else { return "tokens: \(r.main)" }
        guard r.main.model == "claude-sonnet-5-5", r.main.brief == "Please fix it", r.main.result == "All done" else { return "main: \(r.main)" }
        guard let a = r.agents.first, r.agents.count == 1, a.name == "Build viewer", a.brief == "Build the viewer", a.result == "Viewer built", a.finished, a.model == "claude-fable-5-2" else { return "agent: \(r.agents)" }
        guard RunsScan.modelName("claude-sonnet-5-5") == "Sonnet 5.5", RunsScan.modelName("claude-fable-5-2") == "Fable 5.2", RunsScan.modelName("x") == "x" else { return "modelName" }
        guard [950, 41_234, 1_250_000].map(RunsScan.tokens) == ["950", "41k", "1.3M"] else { return "tokens fmt" }
        return nil
    }

    private static func disk(_ home: String) -> String? {
        let b = ["385MB", "179.9MB", "0B", "12.3kB", "1.2GB", "N/A", "junk"].map(DiskScan.bytes)
        guard b == [385_000_000, 179_900_000, 0, 12_300, 1_200_000_000, 0, 0] else { return "bytes: \(b)" }
        guard DiskScan.labels("a=b,c=d=e,x") == ["a": "b", "c": "d=e"], DiskScan.labels("").isEmpty else { return "labels" }
        guard DiskScan.enc("/Users/a b/my_proj.x") == "-Users-a-b-my-proj-x" else { return "enc: " + DiskScan.enc("/Users/a b/my_proj.x") }

        let root = home + "/disk-check/Proj_One"
        let fm = FileManager.default
        try? fm.createDirectory(atPath: root + "/a/node_modules/b/node_modules", withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: root + "/.git", withIntermediateDirectories: true)
        let mb2 = Data(repeating: 7, count: 2_000_000)
        fm.createFile(atPath: root + "/a/node_modules/b/node_modules/big.bin", contents: mb2)
        fm.createFile(atPath: root + "/a/node_modules/small.bin", contents: mb2)
        fm.createFile(atPath: root + "/main.swift", contents: Data("x".utf8))
        fm.createFile(atPath: root + "/compose.yaml", contents: Data())
        let rows = DiskScan.folder(root)
        guard rows.filter({ $0.name.hasSuffix("node_modules") }).map(\.name) == ["a/node_modules"] else { return "folder rows: \(rows.map(\.name))" }
        guard let nm = rows.first(where: { $0.kind == .folder }), nm.bytes >= 4_000_000, nm.removal == .trash else { return "node_modules size" }
        guard rows.contains(where: { $0.kind == .other && $0.name == "Other files" }), !rows.contains(where: { $0.kind == .git }) else { return "other/git rows" }

        let json = #"""
        {"Images":[
         {"ID":"sha256:aaaaaaaaaaaaaaaa","Repository":"web","Tag":"latest","Size":"385MB","UniqueSize":"384.6MB","SharedSize":"0B","Containers":"1"},
         {"ID":"sha256:bbbbbbbbbbbbbbbb","Repository":"proj_one-api","Tag":"dev","Size":"100MB","UniqueSize":"50MB","SharedSize":"50MB","Containers":"0"},
         {"ID":"sha256:cccccccccccccccc","Repository":"postgres","Tag":"16","Size":"400MB","UniqueSize":"400MB","SharedSize":"0B","Containers":"0"}],
         "Containers":[
         {"ID":"c1","Names":"web-1","Image":"web:latest","Labels":"com.docker.compose.project=other,com.docker.compose.project.working_dir=\#(root)/sub","Mounts":"abcdefghijklmnop-data-long","Size":"2MB","State":"running"},
         {"ID":"c2","Names":"stray","Image":"postgres:16","Labels":"","Mounts":"","Size":"1MB","State":"exited"}],
         "Volumes":[
         {"Name":"other_pgdata","Labels":"com.docker.compose.project=other","Size":"10MB","Links":"1"},
         {"Name":"abcdefghijklmnop-data-long-1","Labels":"","Size":"5MB","Links":"0"},
         {"Name":"proj_one_cache","Labels":"com.docker.compose.project=proj_one","Size":"6MB","Links":"0"},
         {"Name":"unrelated","Labels":"","Size":"7MB","Links":"0"}],
         "BuildCache":[{"ID":"x","Size":"1MB","InUse":"false"},{"ID":"y","Size":"2MB","InUse":"false"}]}
        """#
        guard let d = DiskScan.parse(Data(json.utf8)) else { return "docker json not parsed" }
        let c = DiskScan.claim(docker: d, roots: [root])
        let got = Set(c.claimed.map(\.id)), want: Set = ["container:c1", "image:sha256:aaaaaaaaaaaaaaaa:web:latest", "image:sha256:bbbbbbbbbbbbbbbb:proj_one-api:dev",
                                                       "volume:other_pgdata", "volume:abcdefghijklmnop-data-long-1", "volume:proj_one_cache"]
        guard got == want else { return "claimed \(got.symmetricDifference(want))" }
        guard c.claimed.first(where: { $0.kind == .image && $0.name == "proj_one-api:dev" })?.bytes == 50_000_000 else { return "image uses unique size" }
        let left = DiskScan.rows(c.rest)
        guard Set(left.map(\.id)) == ["image:sha256:cccccccccccccccc:postgres:16", "container:c2", "volume:unrelated", "buildCache"],
              left.first(where: { $0.kind == .buildCache })?.bytes == 3_000_000 else { return "unclaimed rows: \(left.map(\.id))" }

        let h = NSHomeDirectory()
        let ok = [DiskScan.mayTrash(root + "/a/node_modules", roots: [root]), DiskScan.mayTrash(h + "/.claude/projects/x", roots: [])]
        let no = [DiskScan.mayTrash(root, roots: [root]), DiskScan.mayTrash(root + "/../x", roots: [root]), DiskScan.mayTrash("/", roots: [root]),
                  DiskScan.mayTrash(h, roots: [root]), DiskScan.mayTrash(root + "/a/../../x", roots: [root]), DiskScan.mayTrash("rel/x", roots: [root])]
        guard !ok.contains(false), !no.contains(true) else { return "mayTrash ok=\(ok) refused=\(no)" }
        return nil
    }

    private static func code() -> String? {
        let m = CodeFiles.parseStatus(" M a.swift\0?? new file.txt\0 D gone.md\0R  src/new.txt\0old.txt\0A  src/added.ts\0MM both.md\0")
        let want: [String: Mark] = ["a.swift": .modified, "new file.txt": .untracked, "gone.md": .deleted,
                                    "src/new.txt": .modified, "src/added.ts": .added, "both.md": .modified]
        guard m.files == want else { return "status parsed as \(m.files)" }
        guard m.dirs == ["src"] else { return "changed folders were \(m.dirs)" }
        let sub = CodeFiles.parseStatus(" M sub/x.swift\0 M other/y.swift\0", prefix: "sub/")
        guard sub.files == ["x.swift": .modified] else { return "prefix not applied: \(sub.files)" }
        let paths = ["src/app/zzz.swift", "docs/app.md", "a/long/dir/main.swift", "main.swift", "README.md"]
        guard CodeFiles.rank("app", in: paths) == ["docs/app.md", "src/app/zzz.swift"] else { return "name match did not beat directory match" }
        guard CodeFiles.rank("MAIN", in: paths) == ["main.swift", "a/long/dir/main.swift"] else { return "shorter path did not win" }
        guard CodeFiles.rank("rdm", in: paths) == ["README.md"], CodeFiles.rank("xyz", in: paths).isEmpty else { return "subsequence matching is off" }
        guard CodeFiles.rank("", in: paths, limit: 2).count == 2 else { return "limit ignored" }
        return nil
    }

    private static func saving(_ home: String) -> String? {
        let dir = home + "/save", f = dir + "/a.sh", fm = FileManager.default
        func put(_ s: String) { try? Data(s.utf8).write(to: URL(fileURLWithPath: f)) }
        func bytes(_ p: String) -> String { fm.contents(atPath: p).map { String(decoding: $0, as: UTF8.self) } ?? "none" }
        func saved(_ r: Saved) -> Bool { if case .saved(let d?) = r { d == CodeFiles.modified(f) } else { false } }
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        put("one\r\n")
        chmod(f, 0o755)
        guard CodeFiles.read(f) == .text("one\r\n"), saved(CodeFiles.save("two\r\n", to: f, base: "one\r\n")), bytes(f).utf8.elementsEqual("two\r\n".utf8) else { return "plain save" }
        guard (try? fm.attributesOfItem(atPath: f)[.posixPermissions]) as? Int == 0o755 else { return "lost the executable bit" }
        put("agent")
        guard CodeFiles.save("mine", to: f, base: "two\r\n") == .conflict, bytes(f) == "agent" else { return "overwrote a changed file" }
        guard saved(CodeFiles.save("mine", to: f, base: nil)), bytes(f) == "mine" else { return "keeping mine did not write" }
        put("caf\u{e9}")  // same letters to String, other bytes
        guard CodeFiles.save("mine", to: f, base: "cafe\u{301}") == .conflict else { return "missed a change of accents" }
        try? fm.createSymbolicLink(atPath: dir + "/link", withDestinationPath: f)
        put("\u{feff}x")
        guard CodeFiles.read(f) == .text("x"), saved(CodeFiles.save("y", to: dir + "/link", base: "x")), Array(bytes(f).utf8) == [0xEF, 0xBB, 0xBF, 0x79],
              (try? fm.destinationOfSymbolicLink(atPath: dir + "/link")) == f else { return "byte order mark or link" }
        chmod(f, 0o444)
        guard case .failed = CodeFiles.save("z", to: f, base: "y"), bytes(f).hasSuffix("y") else { return "wrote a read-only file" }
        chmod(f, 0o644)
        try? fm.removeItem(atPath: f)
        guard CodeFiles.save("z", to: f, base: "y") == .conflict, !fm.fileExists(atPath: f) else { return "brought a deleted file back unasked" }
        put("a\0b")
        return CodeFiles.read(f) == .binary ? nil : "took a file with zero bytes for text"
    }

    /// With the real editor, because what must survive a rename lives in there.
    @MainActor private static func fileActions(_ home: String) -> String? {
        let fm = FileManager.default, root = (home + "/acts").realPath, code = CodeModel()
        func put(_ p: String, _ s: String) { try? fm.createDirectory(atPath: (root + "/" + p as NSString).deletingLastPathComponent, withIntermediateDirectories: true); fm.createFile(atPath: root + "/" + p, contents: Data(s.utf8)) }
        func disk(_ p: String) -> String? { fm.contents(atPath: root + "/" + p).map { String(decoding: $0, as: UTF8.self) } }
        func spin(_ done: () -> Bool) -> Bool {
            // up to 30 s: the first call also waits for the editor to start
            for _ in 0..<600 where !done() { autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) } }
            return done()
        }
        func wait<T>(_ work: @escaping @MainActor () async -> T) -> T? { var r: T?; Task { r = await work() }; _ = spin { r != nil }; return r }
        func text(_ p: String) -> String? { wait { await code.editor.text(root + "/" + p)?.text ?? "nothing" } }
        // Asks the editor itself: calls made while it starts are not answered in the order they were made.
        func loaded(_ p: String) -> Bool { (0..<200).contains { _ in if text(p) != "nothing" { return true }; usleep(50_000); return false } }
        put("src/a.txt", "one"); put("src/b.txt", "taken")

        for bad in ["", "src/", "/x", "../x", "src/../../x", "."] where code.create(bad, folder: false, in: root) == nil { return "accepted the name \(bad)" }
        guard code.create("src/a.txt", folder: false, in: root) != nil, code.create("src", folder: true, in: root) != nil, disk("src/a.txt") == "one" else { return "created over something" }
        guard code.create("src/a.txt/x", folder: false, in: root) != nil else { return "made a file inside a file" }
        guard code.create("new/deep/k\u{f5}rv.md", folder: false, in: root) == nil, disk("new/deep/k\u{f5}rv.md") == "", code.state(root).active == root + "/new/deep/k\u{f5}rv.md" else { return "a new file was not made and opened" }
        guard loaded("new/deep/k\u{f5}rv.md"), text("new/deep/ko\u{303}rv.md") == "" else { return "the other spelling of an accent is another file to the editor" }
        guard code.create("empty", folder: true, in: root) == nil, code.state(root).selected == root + "/empty" else { return "a new folder was not made and selected" }

        let a = root + "/src/a.txt"
        code.open(a, in: root)
        guard loaded("src/a.txt"), text("src/a.txt") == "one" else { return "did not open" }
        _ = wait { await code.editor.edit(a, "one, edited") }
        guard spin({ code.dirty.contains(a) }), code.unsaved(at: root + "/src") == 1 else { return "an edit was not noticed" }
        guard code.rename(a, to: root + "/src/b.txt", in: root) != nil, disk("src/b.txt") == "taken", disk("src/a.txt") == "one" else { return "a rename replaced a file" }
        guard code.rename(a, to: root + "/src/A.swift", in: root) == nil, code.rename(root + "/src/A.swift", to: root + "/src/a.swift", in: root) == nil,
              code.rename(root + "/src", to: root + "/lib", in: root) == nil else { return "rename refused" }
        let moved = root + "/lib/a.swift"
        guard disk("lib/a.swift") == "one", (try? fm.contentsOfDirectory(atPath: root + "/lib").sorted()) == ["a.swift", "b.txt"] else { return "not renamed on disk" }
        guard code.state(root).open.contains(moved), code.state(root).active == moved, code.dirty == [moved], text("lib/a.swift") == "one, edited", text("src/a.txt") == "nothing" else { return "the open file did not follow: \(code.state(root)) \(code.dirty)" }
        guard spin({ code.editor.language == "swift" }) else { return "the language is still \(code.editor.language)" }
        guard wait({ await code.save(moved) }) == true, disk("lib/a.swift") == "one, edited", disk("src/a.txt") == nil, spin({ code.dirty.isEmpty }) else { return "saving after a rename" }
        // a new file may take the old name
        guard code.create("src/a.txt", folder: false, in: root) == nil, loaded("src/a.txt"), text("src/a.txt") == "", text("lib/a.swift") == "one, edited" else { return "the old name is not free again" }
        _ = wait { await code.editor.edit(moved, "more") }
        guard spin({ code.dirty == [moved] }) else { return "an edit after a rename went to the wrong file: \(code.dirty)" }

        // ⌘N: no file until it is saved, and saving asks for the name
        put("lib/Untitled-1", "someone's")
        code.addUntitled(in: root + "/lib", root: root)
        let blank = root + "/lib/Untitled-2"
        guard code.state(root).active == blank, code.untitled == [blank], disk("lib/Untitled-2") == nil, loaded("lib/Untitled-2") else { return "no untitled tab: \(code.state(root).active ?? "-")" }
        _ = wait { await code.editor.edit(blank, "fresh") }
        code.askName = { _ in nil }
        guard spin({ code.dirty.contains(blank) }), wait({ await code.save(blank) }) == false, code.untitled == [blank], text("lib/Untitled-2") == "fresh" else { return "cancelling the name lost the untitled tab" }
        code.askName = { _ in URL(fileURLWithPath: root + "/lib/notes.swift") }
        let named = root + "/lib/notes.swift"
        guard wait({ await code.save(blank) }) == true, disk("lib/notes.swift") == "fresh", disk("lib/Untitled-2") == nil, disk("lib/Untitled-1") == "someone's" else { return "an untitled tab was not saved under its name" }
        guard code.untitled.isEmpty, code.state(root).active == named, !code.state(root).open.contains(blank), spin({ code.dirty == [moved] }), text("lib/notes.swift") == "fresh" else { return "the tab did not take the name: \(code.state(root).open) \(code.dirty)" }
        _ = wait { await code.editor.edit(named, "fresh, again") }
        guard spin({ code.dirty.contains(named) }), wait({ await code.save(named) }) == true, disk("lib/notes.swift") == "fresh, again" else { return "the second save of a named tab" }

        // moved inside the test folder, never to the owner's Trash
        do { try code.trash(root + "/lib", in: root) { try fm.moveItem(at: $0, to: URL(fileURLWithPath: home + "/acts-gone")) } } catch { return "trash: \(error.localizedDescription)" }
        guard !fm.fileExists(atPath: root + "/lib"), !code.state(root).open.contains(moved), code.dirty.isEmpty, code.state(root).open.count == 2 else { return "trashed files are still open: \(code.state(root).open)" }
        return nil
    }

    @MainActor private static func panes() -> String? {
        let t = Terminals(), p = UUID()
        func new(_ place: Terminals.Place = .here, from: String? = nil) -> String { t.newTerminal(in: p, place, from: from); return t.focused ?? "" }
        func shown() -> String { t.layout(p)?.shape ?? "" }
        let a = new(), b = new(.right), c = new(.below, from: a)
        guard shown() == "r(s(\(a),\(c)),\(b))", t.focusedPane(p) == c else { return "splits: \(shown())" }
        let kept = t.layout(p)?.id, d = new()
        guard shown() == "r(s(\(a),\(d)),\(b))", t.layout(p)?.id == kept else { return "a new terminal did not take the focused pane's place" }
        t.show(c, in: p)
        guard shown() == "r(s(\(a),\(c)),\(b))" else { return "showing a hidden terminal: \(shown())" }
        t.show(d, in: p, split: .right); t.show(b, in: p)
        guard shown() == "r(s(\(a),r(\(c),\(d))),\(b))", t.focusedPane(p) == b else { return "open to the side: \(shown())" }
        t.show(a, in: p, split: .above)
        guard shown() == "r(s(\(a),r(\(c),\(d))),\(b))", t.focusedPane(p) == a else { return "a shown terminal stays where it is: \(shown())" }
        t.hide(d, in: p); t.hide(a, in: p)
        guard shown() == "r(\(c),\(b))" else { return "closing: \(shown())" }
        t.hide(c, in: p); t.hide(b, in: p)
        return shown().isEmpty && new() != "" && t.paneIDs(p).count == 1 ? nil : "empty and first pane"
    }

    private static func mcp(_ home: String) -> String? {
        MainActor.assumeIsolated { () -> String? in
            let store = Store()
            let dir = home + "/mcp-project"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            store.projects = [Project(name: "p", path: dir)]
            // The stdio server answering one message, with tool calls going straight to the store.
            func rpc(_ method: String, _ params: [String: Any] = [:], cwd: String = dir) -> [String: Any] {
                let reply = McpServer.respond(to: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]) { tool, args in
                    let data = MainActor.assumeIsolated { store.mcp(["architect_mcp": tool, "cwd": cwd, "client": "check", "args": args]) }
                    let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                    return (o["text"] as? String ?? "", o["error"] as? Bool ?? true)
                }
                return reply?["result"] as? [String: Any] ?? ["rpcError": reply?["error"] ?? "none"]
            }
            func call(_ tool: String, _ args: [String: Any], cwd: String = dir) -> (text: String, error: Bool) {
                let r = rpc("tools/call", ["name": tool, "arguments": args], cwd: cwd)
                return (((r["content"] as? [[String: Any]])?.first?["text"] as? String) ?? "", r["isError"] as? Bool ?? true)
            }
            let hello = rpc("initialize", ["protocolVersion": "2025-06-18", "clientInfo": ["name": "check"]])
            guard hello["protocolVersion"] as? String == "2025-06-18", (hello["instructions"] as? String)?.contains("add_task") == true
            else { return "bad initialize result" }
            guard (rpc("tools/list")["tools"] as? [[String: Any]])?.count == 8 else { return "expected eight tools" }
            if McpServer.respond(to: ["jsonrpc": "2.0", "method": "notifications/initialized"], call: { _, _ in ("", false) }) != nil { return "answered a notification" }
            if rpc("nope")["rpcError"] == nil { return "unknown method was not an error" }

            if call("add_task", ["title": "  Write the parser  ", "detail": "In src/parser"]).error { return "add_task failed" }
            _ = call("add_task", ["title": "Write the parser"])
            guard store.projects[0].tasks.count == 1, let t = store.projects[0].tasks.first, t.status == .inbox,
                  t.title == "Write the parser", t.detail == "In src/parser", t.source == "From check" else { return "task not filed once, as given" }
            if !call("add_task", ["title": " "]).error { return "empty title accepted" }
            let id = String(t.id.uuidString.prefix(8)).lowercased()
            if !call("list_tasks", [:]).text.contains("TSK-1 [inbox] Write the parser") { return "list_tasks does not show the task" }
            if call("update_task", ["id": id, "status": "review"]).error || store.projects[0].tasks[0].status != .review { return "update_task did not move it" }
            if !call("update_task", ["id": "zzzz", "status": "done"]).error || !call("update_task", ["id": id, "status": "bogus"]).error { return "bad update accepted" }
            if call("propose_decision", ["title": "Use SQLite", "rationale": "One file"]).error { return "propose_decision failed" }
            guard store.projects[0].decisions.count == 1, store.projects[0].decisions[0].status == .proposed else { return "decision not proposed" }
            if !call("add_task", ["title": "x"], cwd: home).error { return "a folder outside every project was accepted" }
            return nil
        }
    }

    private static func git(_ home: String) -> String? {
        let repo = home + "/repo"
        try? FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        if Git.state(in: repo) != nil { return "a plain folder was taken for a repository" }
        let id = ["-c", "user.name=check", "-c", "user.email=check@example.invalid"]
        if Git.recent(in: repo) != nil { return "recent commits of a plain folder" }
        Git.run(["init", "-q", "-b", "main"], in: repo)
        guard Git.recent(in: repo) == Git.Recent() else { return "recent before the first commit" }
        try? "one".write(toFile: repo + "/a.txt", atomically: true, encoding: .utf8)
        Git.run(["add", "a.txt"], in: repo)
        guard Git.run(id + ["commit", "-q", "-m", "one"], in: repo).ok else { return "could not commit" }
        Git.run(["branch", "feature"], in: repo)
        Git.run(id + ["commit", "-q", "--allow-empty", "-m", "two"], in: repo)
        Git.run(["branch", "-q", "--set-upstream-to=feature"], in: repo)
        guard let recent = Git.recent(in: repo), recent.commits.map(\.subject) == ["two", "one"], recent.commits[0].author == "check",
              recent.ahead == 1, recent.behind == 0 else { return "recent commits or distance to upstream" }
        Git.run(["reset", "-q", "--hard", "feature"], in: repo)
        guard let s = Git.state(in: repo), s.branch == "main", s.branches == ["feature", "main"], s.worktrees.count == 1
        else { return "wrong state after init" }
        if let e = Git.switchBranch("feature", in: repo) { return "switch failed: \(e)" }
        if Git.state(in: repo)?.branch != "feature" { return "branch did not change" }
        try? "two".write(toFile: repo + "/a.txt", atomically: true, encoding: .utf8)
        if Git.switchBranch("main", in: repo) == nil { return "switched over uncommitted changes" }
        if Git.state(in: repo)?.branch != "feature" { return "branch changed despite refusal" }
        let added = Git.addWorktree(branch: "topic/new", repo: repo)
        guard let path = added.path else { return "worktree failed: \(added.error ?? "")" }
        guard path.hasSuffix("/repo.worktrees/topic-new"),
              Git.state(in: path)?.branch == "topic/new", Git.state(in: repo)?.worktrees.count == 2,
              Git.mainCheckout(of: path)?.realPath == repo.realPath else { return "wrong state after adding a worktree" }
        if Git.addWorktree(branch: "--force", repo: repo).path != nil { return "accepted an option as a branch name" }
        return nil
    }

    /// Our own daemon, so it can be stopped by pid afterwards.
    static func startDaemon(_ program: String? = nil) -> Process? {
        guard let exe = program ?? Bundle.main.executablePath else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = ["--daemon"]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        // Wait for this daemon only: ensureRunning() would start a second one if ours is not listening yet,
        // and whichever lost the race for the socket would be the one we hold, leaving the other running.
        for _ in 0..<30 {
            usleep(100_000)
            if let fd = DaemonClient.connect() { close(fd); return p }
        }
        p.terminate()
        return nil
    }

    private static func terminal() -> String? {
        let id = UUID().uuidString
        let lock = NSLock()
        var output = [UInt8]()
        guard let conn = Attached(id: id, project: "check", cwd: "/tmp", cols: 80, rows: 24,
                                  onData: { lock.lock(); output += $0; lock.unlock() }, onClose: {}) else { return "attach failed" }
        conn.send(Array("echo check-$((40+2))\n".utf8)[...])
        let deadline = Date().addingTimeInterval(5)
        var seen = false
        while Date() < deadline, !seen {
            usleep(50_000)
            lock.lock(); seen = String(decoding: output, as: UTF8.self).contains("check-42"); lock.unlock()
        }
        guard seen else { return "check-42 never arrived" }
        conn.send(Array("printf '\\033]0;* Topic 42\\007'; sleep 5\n".utf8)[...])  // sleep: the prompt may set a title of its own
        var topic: String?, busy: Bool?
        for _ in 0..<60 where topic != "Topic 42" {
            usleep(50_000)
            let s = DaemonClient.list()?.first { $0.id == id }
            (topic, busy) = (s?.topic, s?.busy)
        }
        guard topic == "Topic 42" else { return "topic is \(topic ?? "missing")" }
        guard busy == true else { return "not busy while sleep runs" }
        DaemonClient.kill(id)
        conn.close()
        guard let after = DaemonClient.list() else { return "list failed" }
        return after.contains(where: { $0.id == id }) ? "session still listed after kill" : nil
    }

    /// A copy of this program at a path like Claude Code's stands in for Claude: the daemon tells it by that path.
    /// Run as the MCP server it waits for input until ⌃C. (A copy of a system program such as `sleep` is killed at start.)
    @MainActor private static func status(_ home: String) -> String? {
        let fm = FileManager.default, fake = home + "/claude/versions/9.9.9"
        try? fm.createDirectory(atPath: home + "/claude/versions", withIntermediateDirectories: true)
        guard let exe = Bundle.main.executablePath, (try? fm.copyItem(atPath: exe, toPath: fake)) != nil else { return "no stand-in for claude" }
        let t = Terminals(), id = UUID().uuidString, project = UUID()
        guard let conn = Attached(id: id, project: project.uuidString, cwd: "/tmp", cols: 80, rows: 24, onData: { _ in }, onClose: {}) else { return "attach failed" }
        defer { DaemonClient.kill(id); conn.close() }
        func session() -> SessionInfo? {
            var done = false
            Task { await t.refresh(); done = true }
            for _ in 0..<100 where !done { autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) } }
            return t.sessions.first { $0.id == id }
        }
        /// Claude with that glyph in its title has this status within 3 s.
        func claude(_ glyph: String, is want: WorkMark) -> Bool {
            conn.send(Array("printf '\\033]0;\(glyph) Topic\\007'; '\(fake)' --mcp\n".utf8)[...])
            defer { conn.send([3]) }
            return (0..<100).contains { _ in
                usleep(50_000)
                return session().map { $0.title == "claude" && $0.topic == "Topic" && t.mark($0.id) == want } ?? false
            }
        }
        guard claude("◐", is: .working) else { return "Claude with ◐ in its title is not working: \(String(describing: session()))" }
        guard claude("✳", is: .idle) else { return "Claude with ✳ in its title is not idle: \(String(describing: session()))" }
        guard let s = session() else { return "session gone" }
        func hook(_ event: String, _ terminal: String = id, _ pids: [Int] = []) -> WorkMark? {
            t.hook(["hook_event_name": event, "architect_terminal": terminal, HookServer.pidsKey: pids + [s.pid]])
            return t.mark(s.id)
        }
        let before = t.mark(s.id)
        guard hook("Notification", "elsewhere") == before else { return "a hook from another terminal changed the status" }
        guard hook("Notification", id, [4_000_000]) == .needsInput, t.rollUp(project)?.mark == .needsInput else { return "not waiting after Notification" }
        guard hook("UserPromptSubmit") == .working else { return "not working after UserPromptSubmit" }
        guard hook("Stop") == .done, t.rollUp(project)?.mark == .done, t.rollUp(UUID()) == nil else { return "not ready for review after Stop" }

        // Resuming: SessionStart says which Claude session a terminal runs; it is offered again once the terminal is gone.
        let store = Store()
        store.projects = [Project(id: project, name: "status", path: "/tmp")]
        t.store = store
        func sessions() -> [ClaudeSession] { store.projects[0].claudeSessions ?? [] }
        func until(_ ok: () -> Bool) -> Bool { (0..<100).contains { _ in usleep(50_000); _ = session(); return ok() } }
        let s1 = UUID().uuidString.lowercased(), s2 = UUID().uuidString.lowercased()
        t.hook(["hook_event_name": "SessionStart", "session_id": "not-a-uuid", "cwd": "/tmp", "architect_terminal": id, HookServer.pidsKey: [s.pid]])
        t.hook(["hook_event_name": "SessionStart", "session_id": s1, "cwd": "/tmp", "architect_terminal": id, HookServer.pidsKey: [4_000_000, s.pid]])
        guard sessions().map(\.id) == [s1], sessions()[0].terminal == id, sessions()[0].running else { return "SessionStart not remembered: \(sessions())" }
        conn.send(Array("'\(fake)' --mcp\n".utf8)[...])
        guard until({ session()?.title == "claude" }) else { return "stand-in for claude did not start" }
        conn.send([3])
        guard until({ sessions().first?.running == false }) else { return "Claude exiting did not end its session" }
        t.hook(["hook_event_name": "SessionStart", "session_id": s2, "cwd": "/tmp", "architect_terminal": id, HookServer.pidsKey: [s.pid]])
        guard t.resumable(store.projects[0]).isEmpty else { return "offered while its terminal runs" }
        DaemonClient.kill(id)
        guard until({ t.resumable(store.projects[0]).map(\.id) == [s2] }) else { return "a gone terminal's session is not offered: \(sessions())" }
        t.dismiss(sessions()[1])
        guard t.resumable(store.projects[0]).isEmpty, store.projects[0].session(for: UUID()) == nil else { return "dismissed session still offered" }
        return nil
    }

    /// Claude Code's dialogs are found in its output however it is cut, and its working line is not one.
    private static func prompts() -> String? {
        let trust = "\u{1b}[2mQuick\u{1b}[1Csafety\u{1b}[1Ccheck\u{1b}]0;x\u{07}\r\n❯\u{1b}[1CNo,\u{1b}[1Cexit\r\n  Yes,\u{1b}[1CI\u{1b}[1Ctrust\u{1b}[1Cthis\u{1b}[1Cfolder\u{1b}[22m"
        let bytes = Array(trust.utf8)
        for cut in [1, 7, bytes.count] {
            var scanner = Daemon.PromptScanner()
            let found = stride(from: 0, to: bytes.count, by: cut).map { scanner.feed(bytes[$0..<min($0 + cut, bytes.count)]) }.contains(true)
            if !found { return "trust dialog not found when fed \(cut) bytes at a time" }
        }
        var scanner = Daemon.PromptScanner()
        if scanner.feed(Array("✻ Thinking… (esc to interrupt)".utf8)[...]) { return "the working line counted as a dialog" }
        if !scanner.feed(Array("Esc\u{1b}[1Cto\u{1b}[1Ccancel".utf8)[...]) { return "permission footer not found" }
        return nil
    }

    private static func titles() -> String? {
        let glyphs: [(String, Bool)] = [("◐ Topic", true), ("⠂ Topic", true), ("✳ Topic", false), ("Claude Code", false), ("", false)]
        for (title, want) in glyphs {
            var scanner = Daemon.TitleScanner()
            _ = scanner.feed(Array("\u{1b}]0;\(title)\u{07}".utf8)[...])
            if Daemon.working(title) != want || scanner.working != want { return "\"\(title)\" working: \(!want)" }
        }
        let cases: [(String, String?)] = [
            ("a\u{1b}]0;✳ Fix ä “x”\u{07}b", "Fix ä “x”"), ("\u{1b}]2;One\u{1b}\\\u{1b}]0;Two\u{1b}\\", "Two"),
            ("\u{1b}]0;Kept\u{07}\u{1b}]0;✳ \u{07}", "Kept"), ("\u{1b}]7;file:///x\u{07}\u{1b}[0m]0;no\u{07}", nil),
            ("\u{1b}]52;c;" + String(repeating: "A", count: 9000) + "\u{07}\u{1b}]0;After\u{07}", "After"), ("\u{1b}]0;open", nil)]
        for (i, c) in cases.enumerated() {
            let bytes = Array(c.0.utf8)
            for size in [1, 3, bytes.count] {
                var scanner = Daemon.TitleScanner(), last: String?
                for at in stride(from: 0, to: bytes.count, by: size) { last = scanner.feed(bytes[at..<min(at + size, bytes.count)]) ?? last }
                if last != c.1 { return "case \(i) in pieces of \(size): \(last ?? "nil")" }
            }
        }
        return nil
    }

    private static func quit(_ daemon: Process) -> String? {
        let id = UUID().uuidString
        guard let conn = Attached(id: id, project: "check", cwd: "/tmp", cols: 80, rows: 24, onData: { _ in }, onClose: {}) else { return "attach failed" }
        defer { conn.close() }
        var shell: Int?
        for _ in 0..<20 where shell == nil { usleep(50_000); shell = DaemonClient.list()?.first { $0.id == id }?.pid }
        guard let shell, shell > 0 else { return "no shell" }
        DaemonClient.quit()
        for _ in 0..<60 where daemon.isRunning || Darwin.kill(pid_t(shell), 0) == 0 { usleep(50_000) }
        if daemon.isRunning { return "daemon still running" }
        if Darwin.kill(pid_t(shell), 0) == 0 { return "shell still running" }
        return FileManager.default.fileExists(atPath: Daemon.socketPath) ? "socket left behind" : nil
    }

    private static func parser(_ home: String) -> String? {
        let dir = home + "/proj"
        try? FileManager.default.createDirectory(atPath: dir + "/sub", withIntermediateDirectories: true)
        let cwd = URL(fileURLWithPath: dir).resolvingSymlinksInPath().path
        return MainActor.assumeIsolated { () -> String? in
            let store = Store()
            store.projects = [Project(name: "outer", path: "/nonexistent"), Project(name: "p", path: dir), Project(name: "sub", path: dir + "/sub")]
            let p = { (tool: String, input: String, response: String) in payload(tool, input, response, cwd: cwd) }
            let create1 = p("TaskCreate", #"{"subject":"Write the hello world script","description":"Create it.","activeForm":"Writing"}"#, #"{"task":{"id":"1","subject":"Write the hello world script"}}"#)
            let create2 = p("TaskCreate", #"{"subject":"Run the script to verify output","description":"Run it.","activeForm":"Running"}"#, #"{"task":{"id":"2","subject":"Run the script to verify output"}}"#)
            let done1 = p("TaskUpdate", #"{"taskId":"1","status":"completed"}"#, #"{"success":true,"taskId":"1","statusChange":{"from":"pending","to":"completed"}}"#)
            let done2 = p("TaskUpdate", #"{"taskId":"2","status":"completed"}"#, #"{"success":true,"taskId":"2"}"#)
            [create1, create2, create1, create2].forEach(store.ingest)
            let tasks = { store.projects[1].tasks }
            guard tasks().count == 2, tasks().allSatisfy({ $0.status == .inbox }) else { return "expected 2 inbox tasks, got \(tasks().map(\.title))" }
            guard tasks()[0].source == "From claude · ba51e5ad", tasks()[0].detail == "Create it." else { return "source/detail wrong" }
            store.ingest(done1)
            guard tasks()[0].status == .done, tasks()[1].status == .inbox else { return "completed did not move to done" }
            store.projects[1].tasks[1].status = .dev  // the user moved it: a later completion still finishes it, a re-seen create does not undo it
            store.ingest(create2)
            guard tasks()[1].status == .dev, tasks().count == 2 else { return "re-seen item moved or duplicated" }
            store.ingest(done2)
            guard tasks()[1].status == .done else { return "completed after user move not done" }
            // a cwd inside the nested project goes to it, one elsewhere is dropped
            store.ingest(payload("TaskCreate", #"{"subject":"nested"}"#, #"{"task":{"id":"9"}}"#, cwd: cwd + "/sub/deeper"))
            store.ingest(payload("TaskCreate", #"{"subject":"elsewhere"}"#, #"{"task":{"id":"9"}}"#, cwd: "/definitely/elsewhere"))
            guard store.projects[2].tasks.map(\.title) == ["nested"], store.projects[0].tasks.isEmpty, tasks().count == 2 else { return "longest-prefix routing wrong" }
            // todo lists: completed-on-first-sight skipped, plans split into steps
            store.ingest(p("TodoWrite", #"{"todos":[{"content":"a","status":"completed"},{"content":"b","status":"pending"}]}"#, "{}"))
            guard tasks().count == 3, tasks()[2].title == "b" else { return "TodoWrite handling wrong" }
            let plan = "Plan\\n1. **First** step\\n   - sub\\n2) Second\\nnotes"
            store.ingest(p("ExitPlanMode", #"{"plan":"\#(plan)"}"#, "{}"))
            guard tasks().count == 5, tasks()[3].title == "First step", tasks()[4].detail?.contains("notes") == true else { return "plan steps wrong" }
            store.ingest(p("ExitPlanMode", "{\"plan\":\"## Just prose\\nno steps\"}", "{}"))
            guard tasks().count == 6, tasks()[5].title == "Just prose" else { return "plan without steps wrong" }
            return nil
        }
    }

    private static func projects() -> String? {
        let file = supportDir.appendingPathComponent("projects.json")
        func text(_ ext: String) -> String? { try? String(contentsOf: file.appendingPathExtension(ext), encoding: .utf8) }
        return MainActor.assumeIsolated { () -> String? in
            for broken in ["{first", "{second"] {
                try? broken.write(to: file, atomically: true, encoding: .utf8)
                let store = Store()
                guard store.projects.isEmpty, store.unreadable != nil, !store.isNew else { return "a broken file was not noticed" }
                store.addProject(at: URL(fileURLWithPath: "/nonexistent/one"))
            }
            guard text("broken") == "{first", text("broken-2") == "{second" else { return "a broken file was lost" }
            let store = Store()
            guard store.unreadable == nil, store.projects.map(\.name) == ["one"] else { return "a good file was not read" }
            let one = store.projects[0].id, two = store.addProject(at: URL(fileURLWithPath: "/nonexistent/two"))
            store.moveProject(two, by: 1); store.moveProject(one, by: -1)  // already at the ends
            store.moveProject(two, by: -1)
            store.renameProject(one, to: " Uno "); store.renameProject(two, to: "  ")
            guard Store().projects.map(\.name) == ["two", "Uno"] else { return "order or name not saved: \(Store().projects.map(\.name))" }

            var task = TaskItem(title: "T", detail: "D")
            guard task.prompt == "T\n\nD", TaskItem(title: "T").prompt == "T" else { return "a plain description is not sent as it is" }
            task.agentKey = "s:plan:T"
            guard task.prompt.hasPrefix("T\n\nThis task is one step of the plan"), task.prompt.hasSuffix("\n\nD") else { return "a plan step lost its wording" }
            // how Send to dev starts Claude
            guard SendWith.clean(" /work ") == "/work", SendWith.clean("scout-plan-build:work") != nil, SendWith.clean("") == "" else { return "a good command or agent name was refused" }
            for bad in ["a b", "x';rm", "/", "$(x)", "-p", "/-x"] where SendWith.clean(bad) != nil { return "took \(bad) for a name" }
            let plain = SendWith.launch("bad name", prompt: "T", file: "/a'b"), cmd = SendWith.launch("/work", prompt: "T\n\nD", file: "/f"), agent = SendWith.launch("rev", prompt: "T", file: "/f")
            guard plain.line == "claude -- \"$(cat '/a'\\''b'; rm -f '/a'\\''b')\"\n", plain.text == "T" else { return "plain launch: \(plain)" }
            guard cmd.text == "/work T\n\nD", cmd.line == "claude -- \"$(cat '/f'; rm -f '/f')\"\n" else { return "command launch: \(cmd)" }
            guard agent.text == "T", agent.line.hasPrefix("claude --agent 'rev' -- \"$(cat ") else { return "agent launch: \(agent)" }
            // the project's own command for Claude
            guard ClaudeCommand.clean(" claude-personal ") == "claude-personal", ClaudeCommand.clean("") == "", ClaudeCommand.clean("claude") == "" else { return "a good Claude command was refused" }
            for bad in ["a b", "x;rm", "-p", "$(x)", "~/bin/c", "FOO=1 claude"] where ClaudeCommand.clean(bad) != nil { return "took \(bad) for a Claude command" }
            let own = SendWith.launch("rev", prompt: "T", file: "/f", claude: "claude-personal")
            guard own.line == "claude-personal --agent 'rev' -- \"$(cat '/f'; rm -f '/f')\"\n" else { return "own command launch: \(own)" }
            guard SendWith.launch("", prompt: "T", file: "/f", claude: "x;rm").line.hasPrefix("claude -- ") else { return "a bad Claude command was typed" }
            // resuming a Claude session
            let sid = UUID(uuidString: "0B9A3C55-1F2E-4D6A-9C1B-2A3B4C5D6E7F")!
            guard SendWith.launch("rev", prompt: "T", file: "/f", session: sid).line.hasPrefix("claude --session-id 0b9a3c55-1f2e-4d6a-9c1b-2a3b4c5d6e7f --agent 'rev' -- ") else { return "session id not passed" }
            let c = ClaudeSession(id: "0b9a3c55-1f2e-4d6a-9c1b-2a3b4c5d6e7f", terminal: "t1", cwd: "/p", command: "claude-personal", name: "n")
            guard Resume.line(c) == "claude-personal --resume 0b9a3c55-1f2e-4d6a-9c1b-2a3b4c5d6e7f\n",
                  Resume.line(ClaudeSession(id: "x; rm -rf ~", terminal: "t", cwd: "/", command: "claude", name: "")) == nil,
                  Resume.line(ClaudeSession(id: c.id, terminal: "t", cwd: "/", command: "a b", name: "")) == nil else { return "resume line: \(Resume.line(c) ?? "nil")" }
            let tid = UUID(), s1 = UUID().uuidString, s2 = UUID().uuidString, s3 = UUID().uuidString
            var list = Resume.record([], session: s1, terminal: "t1", cwd: "/p", command: "claude", name: "Fix it", task: tid)
            list = Resume.record(list, session: s2, terminal: "t1", cwd: "/p", command: "claude", name: nil, task: nil)  // /clear in t1
            guard list.count == 2, !list[0].running, list[1].running, list[1].name == "Claude" else { return "a new session in a terminal did not end the old one" }
            list = Resume.record(list, session: s1, terminal: "t2", cwd: "/p", command: "claude", name: nil, task: nil)  // s1 resumed in t2
            guard list.count == 2, list[1].id == s1, list[1].task == tid, list[1].name == "Fix it", list[1].terminal == "t2" else { return "a resumed session lost its task or name" }
            var rp = Project(name: "r", path: "/p"); rp.claudeSessions = list
            guard rp.resumable(live: ["t1", "t2"]).isEmpty, rp.resumable(live: ["t1"]).map(\.id) == [s1], rp.resumable(live: []).map(\.id) == [s1, s2], rp.session(for: tid)?.id == s1 else { return "resumable: \(rp.resumable(live: []))" }
            for _ in 0..<Resume.keep { list = Resume.record(list, session: UUID().uuidString, terminal: s3, cwd: "/p", command: "claude", name: nil, task: nil) }
            guard list.count == Resume.keep, list.filter(\.running).count == 3, Array(list.prefix(2).map(\.id)) == [s2, s1] else { return "kept sessions: \(list.count)" }
            guard Resume.isClaude(Int(getpid())) == false else { return "took the check for Claude" }
            guard ClaudeCommand.parse("noise\n\u{1b}]7;x\u{7}ARCHITECT_CONFIG_DIR=/Users/a/.claude-personal\n") == "/Users/a/.claude-personal",
                  ClaudeCommand.parse("ARCHITECT_CONFIG_DIR=\n") == nil, ClaudeCommand.parse("") == nil else { return "config folder not read from the shell" }
            guard Project(name: "p", path: "/p").claude == "claude", Project(name: "p", path: "/p", claudeCommand: "c2").claude == "c2" else { return "project command" }
            let kept = ClaudeCommand.own(["CLAUDE_CONFIG_DIR": "/x", "CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "s", "PATH": "/bin", "ANTHROPIC_API_KEY": "k"])
            guard kept == ["PATH": "/bin", "ANTHROPIC_API_KEY": "k"], ClaudeCommand.configDir("claude") == NSHomeDirectory() + "/.claude" else { return "claude took the launcher's config folder: \(kept)" }
            let fm = FileManager.default, h = supportDir.path + "/sw-home", r = supportDir.path + "/sw-proj"
            func w(_ p: String, _ t: String = "x\n") { try? fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true); fm.createFile(atPath: p, contents: Data(t.utf8)) }
            w(r + "/.claude/commands/work.md"); w(r + "/.claude/agents/p.md", "---\nname: planner\n---\nx\n"); w(r + "/.claude/skills/s/SKILL.md")
            w(h + "/.claude/commands/mine.md"); w(h + "/.claude/commands/work.md"); w(h + "/plug/commands/go.md"); w(h + "/plug/agents/a.md"); w(h + "/off/commands/no.md")
            w(h + "/.claude/settings.json", #"{"enabledPlugins":{"pl@m":true,"off@m":false}}"#)
            w(h + "/.claude/plugins/installed_plugins.json", #"{"plugins":{"pl@m":[{"installPath":"\#(h)/plug"}],"off@m":[{"installPath":"\#(h)/off"}]}}"#)
            let found = SendWith.choices(in: r, config: h + "/.claude")
            guard found.commands == ["/work", "/mine", "/pl:go"], found.agents == ["planner", "pl:a"] else { return "choices: \(found)" }
            guard SendWith.choices(in: r, config: "/nonexistent").commands == ["/work"] else { return "choices without a home" }
            store.projects[0].sendWith = "/work"; store.projects[0].tasks = [TaskItem(title: "t", sendWith: "rev")]
            guard Store().projects[0].sendWith == "/work", Store().projects[0].tasks[0].sendWith == "rev", Store().projects[1].sendWith == nil else { return "the choice was not saved" }
            store.setClaudeCommand(store.projects[0].id, to: "claude-personal")
            guard Store().projects[0].claude == "claude-personal", Store().projects[1].claudeCommand == nil else { return "the Claude command was not saved" }
            store.setClaudeCommand(store.projects[0].id, to: nil)
            guard Store().projects[0].claude == "claude" else { return "the Claude command was not cleared" }
            guard ClaudeCommand.names("\u{1b}]7;x\u{7}ARCHITECT_CLAUDE=claude-work\nnoise\nARCHITECT_CLAUDE=claude\nARCHITECT_CLAUDE=a b\nARCHITECT_CLAUDE=cc\n") == ["cc", "claude-work"],
                  ClaudeCommand.choices(used: ["claude", "cc", "cc"], found: ["cc", "claude-work"]) == ["claude", "cc", "claude-work"] else { return "the Claude commands to offer" }
            let asked = store.addProject(at: URL(fileURLWithPath: "/nonexistent/asked"), claude: "claude-personal")
            guard Store().projects.last?.claude == "claude-personal", NewProjects([URL(fileURLWithPath: "/nonexistent/asked")], in: store) == nil,
                  NewProjects([URL(fileURLWithPath: "/nonexistent/asked"), URL(fileURLWithPath: "/nonexistent/new")], in: store)?.urls.count == 1 else { return "a project was not added with its Claude command" }
            store.removeProject(asked)
            store.projects[0].claudeSessions = [c]
            guard let back = Store().projects[0].claudeSessions?.first, back.id == c.id, back.command == c.command, back.running, Store().projects[1].claudeSessions == nil else { return "Claude sessions were not saved" }

            var p = Project(name: "p", path: "/p")
            guard p.removalWarning(terminals: 0) == "The folder itself is not touched." else { return "warning for an empty project" }
            p.tasks = [task]; p.decisions = [Decision(title: "a"), Decision(title: "b")]
            guard p.removalWarning(terminals: 1) == "This deletes its 1 task and 2 decisions. That can't be undone. 1 running terminal will be stopped. The folder itself is not touched." else { return p.removalWarning(terminals: 1) }
            return nil
        }
    }

    private static func installer(_ home: String) -> String? {
        let url = URL(fileURLWithPath: home + "/settings.json")
        let original = #"{"model":"x","hooks":{"PostToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"echo mine"}]}],"Stop":[{"hooks":[{"type":"command","command":"echo stop"}]}]}}"#
        try? Data(original.utf8).write(to: url)
        let cmd = HookInstaller.command(socket: home + "/hooks.sock")
        HookInstaller.install(settingsAt: url, command: cmd)
        HookInstaller.install(settingsAt: url, command: cmd)
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        guard text.components(separatedBy: "hooks.sock").count - 1 == HookInstaller.events.count else { return "expected one copy per event" }
        guard text.contains("echo mine"), text.contains("echo stop"), text.contains("\"model\"") else { return "unrelated content lost" }
        HookInstaller.uninstall(settingsAt: url)
        let a = try? JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary
        guard let a, a == (try? JSONSerialization.jsonObject(with: Data(original.utf8))) as? NSDictionary else { return "uninstall did not restore the original" }
        // not valid JSON: left untouched
        try? Data("{nope".utf8).write(to: url)
        HookInstaller.install(settingsAt: url, command: cmd)
        guard (try? String(contentsOf: url, encoding: .utf8)) == "{nope" else { return "invalid file was modified" }
        // a file we created is removed again
        let fresh = URL(fileURLWithPath: home + "/fresh.json")
        HookInstaller.install(settingsAt: fresh, command: cmd)
        HookInstaller.uninstall(settingsAt: fresh)
        return FileManager.default.fileExists(atPath: fresh.path) ? "empty file left behind" : nil
    }

    private static func themes(_ home: String) -> String? {
        func contrast(_ a: UInt32, _ b: UInt32) -> Double {
            let l = [Palette.luminance(a), Palette.luminance(b)].sorted()
            return (l[1] + 0.05) / (l[0] + 0.05)
        }
        let shown = ThemeSettingsView.groups.flatMap { $0.slots.map(\.slot) }
        guard shown.count == Palette.Slot.allCases.count, Set(shown) == Set(Palette.Slot.allCases) else { return "a color is missing from Settings, or there twice" }
        guard Set(Palette.builtIn.map(\.id)).count == Palette.builtIn.count else { return "two built-in themes share an id" }
        for p in Palette.builtIn {
            if let gap = Palette.Slot.allCases.first(where: { p.colors[$0] == nil }) { return "\(p.name) has no \(gap)" }
            guard p.ansi.count == 16, (Palette.luminance(p[.bg]) < 0.2) == p.dark else { return "\(p.name): terminal colors or dark flag wrong" }
            for back in [Palette.Slot.window, .bg, .card] {
                for (text, least) in [(Palette.Slot.primary, 7.0), (.text, 4.5), (.secondary, 4.5)] where contrast(p[text], p[back]) < least {
                    return "\(p.name): \(text) on \(back) is \(contrast(p[text], p[back]))"
                }
            }
            for tint in [Palette.Slot.accent, .green, .blue, .error, .purple, .yellow, .teal, .orange, .keyword, .string, .number, .type, .tag, .attribute]
            where contrast(p[tint], p[.bg]) < 3 || contrast(p[tint], p[.card]) < 3 { return "\(p.name): \(tint) is too faint" }
            if contrast(p[.comment], p[.bg]) < 2.5 { return "\(p.name): comments are too faint: \(contrast(p[.comment], p[.bg]))" }
        }
        let file = URL(fileURLWithPath: home + "/check-settings.json")
        let a = Preferences(file: file)
        a.edit { $0[.bg] = 0 }
        guard a.current == .architectDark else { return "a built-in theme was changed" }
        a.select(.monokaiPro); a.duplicate()
        a.edit { $0.name = "Mine"; $0[.accent] = 0x123456 }
        let b = Preferences(file: file)
        guard b.current == a.current, b.current.name == "Mine", b.current[.accent] == 0x123456, b.current[.bg] == Palette.monokaiPro[.bg], b.custom.count == 1 else { return "a custom theme did not survive" }
        guard b.connectClaude else { return "connecting Claude Code is not the default" }
        b.connectClaude = false
        guard !Preferences(file: file).connectClaude, Preferences(file: file).current == a.current else { return "the Claude Code choice did not survive" }
        b.deleteCurrent()
        guard b.current == .architectDark, Preferences(file: file).custom.isEmpty else { return "delete failed" }
        // a hand-written theme may leave colors out or get one wrong
        try? ##"{"theme":"x","customThemes":[{"id":"x","name":"Short","dark":false,"colors":{"bg":"#FFEEDD","card":"red","nope":"#000000"}}]}"##.write(to: file, atomically: true, encoding: .utf8)
        let c = Preferences(file: file).current
        guard c.name == "Short", c[.bg] == 0xFFEEDD, c[.card] == Palette.architectLight[.card] else { return "missing colors are not filled in" }
        try? "{oops".write(to: file, atomically: true, encoding: .utf8)
        guard Preferences(file: file).current == .architectDark, (try? String(contentsOf: file.appendingPathExtension("broken"), encoding: .utf8)) == "{oops" else { return "a broken file was not kept" }
        return nil
    }

    private static func hookCommand(_ home: String) -> String? {
        let sock = supportDir.appendingPathComponent("hooks.sock").path
        let url = URL(fileURLWithPath: home + "/hookcmd.json")
        HookInstaller.install(settingsAt: url, command: HookInstaller.command(socket: sock))
        guard let root = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any],
              let g = ((root["hooks"] as? [String: Any])?["SessionStart"] as? [[String: Any]])?.first,
              let command = (g["hooks"] as? [[String: Any]])?.first?["command"] as? String,
              let s = ((root["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])?.first,
              let stopCommand = (s["hooks"] as? [[String: Any]])?.first?["command"] as? String else { return "no installed command" }
        func send(_ body: Data, _ command: String = command, terminal: String = "other") -> (ok: Bool, secs: Double) {
            let p = Process(), inp = Pipe(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", command]
            p.standardInput = inp; p.standardOutput = out; p.standardError = out
            p.environment = ProcessInfo.processInfo.environment.merging(["TERM_PROGRAM": terminal]) { $1 }
            let t0 = Date()
            guard (try? p.run()) != nil else { return (false, 0) }
            try? inp.fileHandleForWriting.write(contentsOf: body)
            try? inp.fileHandleForWriting.close()
            let printed = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus == 0 && printed.isEmpty, Date().timeIntervalSince(t0))
        }
        let box = Box(), got = DispatchSemaphore(value: 0)
        let server = HookServer(path: sock) { box.set($0); got.signal(); return nil }
        guard HookServer.owner(of: sock) == nil else { return "a missing socket has an owner" }
        guard server.start() else { return "server did not start" }
        guard HookServer.owner(of: sock) == getpid() else { return "a second copy would not see the first" }
        let body = Data(#"{"hook_event_name":"SessionStart","session_id":"abc","cwd":"/x"}"#.utf8)
        let live = send(body)
        let arrived = got.wait(timeout: .now() + 2) == .success && box.get()?["session_id"] as? String == "abc"
        // the sender's ancestors come along: that is how a hook finds its terminal
        guard (box.get()?[HookServer.pidsKey] as? [Int])?.contains(Int(getpid())) == true else { return "payload came without the pids of its senders" }
        // a huge or broken payload must not hang or kill it
        _ = send(Data(repeating: UInt8(ascii: "x"), count: HookServer.maxBytes + 1000))
        _ = send(Data("{broken".utf8))
        let again = send(body)
        let arrivedAgain = got.wait(timeout: .now() + 2) == .success
        let stop = Data(#"{"hook_event_name":"Stop","session_id":"abc","cwd":"/x"}"#.utf8)
        let elsewhere = send(stop, stopCommand), leaked = got.wait(timeout: .now() + 0.5) == .success
        let here = send(stop, stopCommand, terminal: "Architect"), told = got.wait(timeout: .now() + 2) == .success
        guard elsewhere.ok, !leaked, here.ok, told, box.get().flatMap(Notices.text) == "Claude finished." else { return "Stop must arrive from our terminals only (leaked \(leaked), told \(told))" }
        server.stop()
        usleep(400_000)
        guard HookServer.owner(of: sock) == nil else { return "a stopped copy still looks alive" }
        let dead = send(body)
        guard live.ok, arrived else { return "payload did not arrive (exit/silence ok: \(live.ok))" }
        guard live.secs < 1, again.secs < 1, arrivedAgain else { return "slow or dead after bad payloads (\(live.secs)s)" }
        guard dead.ok, dead.secs < 1 else { return "without the app: ok=\(dead.ok) \(dead.secs)s" }
        print(String(format: "  hook command %.2fs with the app, %.2fs without", live.secs, dead.secs))
        return nil
    }
}

private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [String: Any]?
    func set(_ v: [String: Any]) { lock.lock(); value = v; lock.unlock() }
    func get() -> [String: Any]? { lock.lock(); defer { lock.unlock() }; return value }
}
