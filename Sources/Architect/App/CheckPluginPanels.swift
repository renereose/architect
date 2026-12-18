import AppKit
import WebKit

extension Check {
    /// Plugin panels: the tab and card registries, panels in plugin.json, the scheme handler's refusals, every bridge
    /// call with and without its permission, grants across an update, the public index, a panel joining and
    /// leaving, and a real web view: one granted and one refused call, and no network without the grant.
    @MainActor static func pluginPanels(_ home: String) -> String? {
        let base = URL(fileURLWithPath: home).appendingPathComponent("panel-check", isDirectory: true)
        try? FileManager.default.removeItem(at: base)
        defer { try? FileManager.default.removeItem(at: base) }
        return panelRegistries() ?? panelParsing(base) ?? panelScheme(base) ?? panelIndex() ?? panelBridge(base) ?? panelWeb(base)
    }

    private static func write(_ dir: URL, _ rel: String, _ text: String) {
        let u = dir.appendingPathComponent(rel)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: u)
    }

    /// Runs an async call to its end on the main actor, turning the run loop meanwhile.
    private final class Box<T> { var value: T? }
    @MainActor private static func await<T>(_ op: @escaping @MainActor () async -> T) -> T? {
        let out = Box<T>()
        Task { @MainActor in out.value = await op() }
        spin(30) { out.value != nil }
        return out.value
    }

    /// Turns the run loop until `done` or about `seconds`.
    @MainActor private static func spin(_ seconds: Double = 10, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) } }
    }

    // MARK: registries

    @MainActor private static func panelRegistries() -> String? {
        let titles = ["Overview", "Tasks", "Sessions", "Code", "Browser", "Agent runs", "Skills & agents", "Decisions", "Runtime", "Architecture", "Disk"]
        let names = ["overview", "tasks", "sessions", "code", "browser", "runs", "skills", "decisions", "runtime", "architecture", "disk"]
        let icons = ["square.grid.2x2", "checklist", "terminal", "chevron.left.forwardslash.chevron.right", "globe", "point.3.connected.trianglepath.dotted",
                     "wand.and.stars", "signpost.right", "bolt.horizontal", "square.stack.3d.up", "internaldrive"]
        let builtIn = TabEntry.registry.all.prefix(names.count)
        guard ProjectTab.allCases.map(\.rawValue) == titles, ProjectTab.allCases.map(\.description) == names,
              builtIn.map(\.tab) == ProjectTab.allCases, builtIn.map(\.title) == titles, builtIn.map(\.icon) == icons,
              builtIn.filter({ !$0.panelled }).map(\.tab) == [.sessions, .code, .browser] else { return "built-in tabs: order, ids, titles or icons" }
        guard "\(ProjectTab.runs)" == "runs", ProjectTab(rawValue: "Agent runs") == .runs, ProjectTab(rawValue: "Overview")?.description == "overview",
              ProjectTab(rawValue: "Nope") == nil, ProjectTab(rawValue: "plugin:a/b") == .plugin("a", "b") else { return "saved tab values" }
        let menu = CommandRegistry.menuBar.filter { $0.id.hasPrefix("tab.") }
        let keys: [String?] = (1...9).map { "cmd+\($0)" } + [nil, nil]
        guard menu.map(\.id) == names.map({ "tab." + $0 }), menu.map(\.title) == titles, menu.map(\.keys) == keys else { return "tab menu items or ⌘1…⌘9" }
        guard OverviewCardEntry.registry.all.prefix(6).map(\.id) == ["waiting", "agents", "inDev", "changes", "running", "commits"],
              OverviewCardEntry.registry.all.prefix(6).map(\.column) == [0, 0, 0, 1, 1, 1] else { return "built-in Overview cards" }
        // a list on its own: sources join after the built-in entries and leave without touching them
        let list = Mounted<String>(["a", "b"])
        list.replace(source: "x", with: ["x1", "x2"])
        list.replace(source: "y", with: ["y1"])
        list.replace(source: "x", with: ["x3"])
        guard list.all == ["a", "b", "x3", "y1"] else { return "a list of entries: \(list.all)" }
        list.replace(source: "x", with: [])
        list.replace(source: "y", with: [])
        return list.all == ["a", "b"] && list.sources.isEmpty ? nil : "entries did not leave"
    }

    // MARK: plugin.json

    @MainActor private static func panelParsing(_ base: URL) -> String? {
        func parse(_ json: String) -> [PluginPanel]? {
            try? Plugin.parsePanels(JSONSerialization.jsonObject(with: Data(json.utf8)))
        }
        guard let good = parse(#"[{"id":"list","where":"tab","title":"List","icon":"list.bullet","page":"panels/list.html"},{"id":"n","where":"overview","title":"N","icon":"number","page":"n.html","height":90},{"id":"t","where":"terminal","title":"T","icon":"bolt","page":"t.html"}]"#),
              good.map(\.place) == [.tab, .overview, .terminal], good[1].height == 90, good[0].height == 180 else { return "panels: a good list" }
        let bad = [#"[{"id":"a","where":"sidebar","title":"A","icon":"bolt","page":"a.html"}]"#, #"[{"id":"a","where":"tab","title":"A","icon":"no.such.symbol.anywhere","page":"a.html"}]"#,
                   #"[{"id":"a","where":"tab","title":"A","icon":"bolt","page":"../a.html"}]"#, #"[{"id":"a","where":"tab","title":"A","icon":"bolt","page":"/a.html"}]"#,
                   #"[{"id":"a","where":"tab","title":"A","icon":"bolt","page":".git/a.html"}]"#, #"[{"id":"a","where":"tab","title":"A","icon":"bolt","page":"a.js"}]"#,
                   #"[{"id":"a","where":"tab","title":"","icon":"bolt","page":"a.html"}]"#, #"[{"id":"A b","where":"tab","title":"A","icon":"bolt","page":"a.html"}]"#,
                   #"[{"id":"a","where":"tab","title":"A","icon":"bolt","page":"a.html","height":5000}]"#, #"{"id":"a"}"#,
                   #"[{"id":"a","where":"tab","title":"A","icon":"bolt","page":"a.html"},{"id":"a","where":"overview","title":"B","icon":"bolt","page":"b.html"}]"#]
        for b in bad where parse(b) != nil { return "panels: accepted \(b)" }
        let dir = base.appendingPathComponent("parse")
        write(dir, "plugin.json", #"{"name":"parse","panels":[{"id":"here","where":"tab","title":"Here","icon":"bolt","page":"p/here.html"},{"id":"gone","where":"tab","title":"Gone","icon":"bolt","page":"p/gone.html"}]}"#)
        write(dir, "p/here.html", "<p>here</p>")
        let p = Plugin.load(dir, scope: .user)
        guard p.panels.map(\.id) == ["here"], p.problems.count == 1, p.counts.contains("1 panel") else { return "a panel without its page: \(p.problems)" }
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../plugins/example-panel-plugin").standardizedFileURL
        let ex = Plugin.load(sample, scope: .user)
        guard ex.manifest?.name == "example-panel-plugin", ex.problems.isEmpty, ex.panels.map(\.place) == [.tab, .overview],
              ex.manifest?.permissions == ["tasks:read", "tasks:write"] else { return "the sample panel plugin: \(ex.problems)" }
        return nil
    }

    // MARK: the scheme handler

    @MainActor private static func panelScheme(_ base: URL) -> String? {
        let fm = FileManager.default, root = base.appendingPathComponent("scheme/plug"), outside = base.appendingPathComponent("scheme/outside")
        write(root, "panels/a.html", "a")
        write(root, ".git/config", "secret")
        write(root, ".hidden.html", "secret")
        write(outside, "secret.txt", "secret")
        write(outside, "dir/x.html", "secret")
        try? fm.createSymbolicLink(at: root.appendingPathComponent("panels/out.txt"), withDestinationURL: outside.appendingPathComponent("secret.txt"))
        try? fm.createSymbolicLink(at: root.appendingPathComponent("outdir"), withDestinationURL: outside.appendingPathComponent("dir"))
        try? fm.createSymbolicLink(at: root.appendingPathComponent("inside.html"), withDestinationURL: root.appendingPathComponent("panels/a.html"))
        let handler = PluginScheme(name: "plug", folder: root, network: false)
        func get(_ s: String) -> Result<URL, PluginScheme.Refusal>? { URL(string: s).map { PluginScheme.file(for: $0, name: "plug", root: handler.root) } }
        guard case .success(let a)? = get("architect-plugin://plug/panels/a.html"), (try? String(contentsOf: a, encoding: .utf8)) == "a",
              case .success? = get("architect-plugin://plug/inside.html?x=1#y") else { return "scheme: its own files" }
        let refused = ["architect-plugin://other/panels/a.html", "architect-plugin://plug/../scheme/outside/secret.txt", "architect-plugin://plug/panels/%2E%2E/%2E%2E/outside/secret.txt",
                       "architect-plugin://plug/panels%2F..%2F..%2Foutside%2Fsecret.txt", "architect-plugin://plug/.git/config", "architect-plugin://plug/.hidden.html",
                       "architect-plugin://plug/panels/out.txt", "architect-plugin://plug/outdir/x.html", "architect-plugin://plug//etc/passwd",
                       "https://plug/panels/a.html", "architect-plugin://user@plug/panels/a.html", "architect-plugin://plug:8080/panels/a.html",
                       "architect-plugin://plug/panels%5C..%5C..%5Coutside%5Csecret.txt"]
        for r in refused {
            guard case .failure(.refused)? = get(r) else { return "scheme: served \(r)" }
        }
        guard case .failure(.notFound)? = get("architect-plugin://plug/panels/none.html"), case .failure(.notFound)? = get("architect-plugin://plug/panels") else { return "scheme: missing files and folders" }
        let policy = PluginScheme.policy(network: false)
        guard policy.contains("connect-src 'self' data: blob:;"), !policy.contains("http"), PluginScheme.policy(network: true).contains("https:") else { return "scheme: content security policy" }
        return nil
    }

    // MARK: the public index

    private static func panelIndex() -> String? {
        let fixture = #"""
        {"plugins": [
          {"name": "one", "repository": "https://github.com/a/one.git", "description": "The first.", "tag": "theme"},
          {"name": "two", "repository": "https://github.com/a/mono.git", "path": "plugins/two", "description": "The second.", "tag": "panel", "extra": 1},
          {"name": "Bad Name", "repository": "https://github.com/a/b.git", "description": "x", "tag": "t"},
          {"name": "http", "repository": "http://github.com/a/b.git", "description": "x", "tag": "t"},
          {"name": "ssh", "repository": "git@github.com:a/b.git", "description": "x", "tag": "t"},
          {"name": "ext", "repository": "https://-oProxyCommand=x/y", "description": "x", "tag": "t"},
          {"name": "spaces", "repository": "https://github.com/a b", "description": "x", "tag": "t"},
          {"name": "newline", "repository": "https://github.com/a/b.git", "description": "line\nbreak", "tag": "t"},
          {"name": "bidi", "repository": "https://github.com/a/b.git", "description": "abc‮evil", "tag": "t"},
          {"name": "empty", "repository": "https://github.com/a/b.git", "description": "  ", "tag": "t"},
          {"name": "tag", "repository": "https://github.com/a/b.git", "description": "x", "tag": "Themes!"},
          {"name": "dots", "repository": "https://github.com/a/b.git", "path": "../etc", "description": "x", "tag": "t"},
          {"name": "abs", "repository": "https://github.com/a/b.git", "path": "/etc", "description": "x", "tag": "t"},
          {"name": "pathnum", "repository": "https://github.com/a/b.git", "path": 3, "description": "x", "tag": "t"},
          {"name": "one", "repository": "https://github.com/a/again.git", "description": "A second one.", "tag": "theme"},
          {"name": "nodesc", "repository": "https://github.com/a/b.git", "tag": "t"},
          "a string",
          {"name": "long", "repository": "https://github.com/a/b.git", "description": "\#(String(repeating: "x", count: 301))", "tag": "t"}
        ]}
        """#
        guard case .success(let index) = PluginIndex.parse(Data(fixture.utf8)) else { return "index: the fixture did not parse" }
        guard index.entries.map(\.name) == ["one", "two"], index.entries[1].path == "plugins/two", index.entries[0].path == nil,
              index.skipped == 16 else { return "index: kept \(index.entries.map(\.name)), left out \(index.skipped)" }
        for bad in ["[]", #"{"plugins": {}}"#, "nope", #"{"plugins": ["# + String(repeating: "{},", count: 600) + "{}]}"] {
            guard case .failure = PluginIndex.parse(Data(bad.utf8)) else { return "index: accepted \(bad.prefix(30))" }
        }
        guard case .failure = PluginIndex.parse(Data(count: PluginIndex.maxBytes + 1)) else { return "index: accepted a file over the limit" }
        // the one in the repository: every entry usable, and each one's folder a plugin that loads cleanly
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardizedFileURL
        guard let data = FileManager.default.contents(atPath: repo.appendingPathComponent("plugins/index.json").path),
              case .success(let ours) = PluginIndex.parse(data), ours.skipped == 0, ours.entries.count >= 2 else { return "index: plugins/index.json" }
        for e in ours.entries {
            let p = Plugin.load(repo.appendingPathComponent(e.path ?? ""), scope: .user)
            guard e.repository == "https://github.com/renereose/architect.git", p.manifest?.name == e.name, p.problems.isEmpty else { return "index: \(e.name) is not its folder's plugin" }
        }
        return nil
    }

    // MARK: grants, the bridge, an update, joining and leaving

    @MainActor private static func panelBridge(_ base: URL) -> String? {
        let fm = FileManager.default
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        let prefs = Preferences(file: base.appendingPathComponent("settings.json"))
        let m = PluginManager(home: base, prefs: prefs, registry: CommandRegistry())
        func wait<T>(_ op: @escaping @MainActor () async -> T) -> T? { Self.await(op) }
        let all = ["tasks:read", "tasks:write", "files:read", "terminal:run", "network"]
        let dir = m.folder.appendingPathComponent("panes")
        write(dir, "plugin.json", #"{"name":"panes","title":"Panes","permissions":["tasks:read","tasks:write","files:read","terminal:run","network","disk:everything"],"panels":[{"id":"list","where":"tab","title":"List","icon":"list.bullet","page":"p.html"},{"id":"n","where":"overview","title":"N","icon":"number","page":"p.html"},{"id":"t","where":"terminal","title":"T","icon":"bolt","page":"p.html"}]}"#)
        write(dir, "p.html", "<p>p</p>")
        m.reload()
        guard let p = m.plugins.first(where: { $0.name == "panes" }), m.isOn(p), m.granted(p.id).isEmpty else { return "a new plugin has grants" }

        // joining: each panel where it goes; a project's plugin only in its project
        let tab = ProjectTab.plugin("panes", "list"), elsewhere = UUID()
        guard TabEntry.registry.all.last?.tab == tab, TabEntry.tabs(of: elsewhere).contains(where: { $0.tab == tab }), TabEntry.shown(tab, in: elsewhere).title == "List",
              OverviewCardEntry.registry.all.contains(where: { $0.id == "panes/n" }), MountedPanel.paneButtons(for: elsewhere).map(\.id) == ["panes/t"],
              Array(TabEntry.registry.all.prefix(11).map(\.tab)) == ProjectTab.allCases else { return "a plugin's panels did not join" }

        // the bridge, with a project of its own
        let store = Store(), folder = base.appendingPathComponent("proj")
        write(folder, "src/main.swift", "print(1)")
        write(base, "outside.txt", "secret")
        try? fm.createSymbolicLink(at: folder.appendingPathComponent("link.txt"), withDestinationURL: base.appendingPathComponent("outside.txt"))
        store.projects = [Project(name: "proj", path: folder.path, key: "PRJ")]
        let project = store.projects[0]
        let mounted = MountedPanel(plugin: p.id, name: p.name, title: p.title, folder: p.folder, panel: p.panels[0], project: nil)
        let bridge = PluginBridge(panel: mounted, project: project.id, store: store, manager: m)
        var asked: [String] = [], ran: [String] = [], opened: [String] = [], answer = PluginBridge.RunAnswer.no
        bridge.ask = { line, _ in asked.append(line); return answer }
        bridge.runLine = { line, _ in ran.append(line) }
        bridge.openFile = { path, _, _ in opened.append(path) }
        let calls: [(String, [String: Any])] = [("tasks.list", [:]), ("tasks.add", ["title": "From a panel"]), ("tasks.setStatus", ["id": "PRJ-1", "status": "done"]),
                                                ("files.open", ["path": "src/main.swift", "line": 3]), ("terminal.run", ["line": "echo hi"])]
        guard Set(PluginBridge.calls.keys) == Set(calls.map(\.0) + ["project", "theme", "permissions"]) else { return "a bridge call is not tested" }
        for (call, args) in calls {
            guard case .failure(let r) = bridge.call(call, args), r.text.contains("Not allowed"), r.text.contains(PluginBridge.calls[call]!!) else { return "\(call) ran without its permission" }
        }
        guard store.projects[0].tasks.isEmpty, ran.isEmpty, opened.isEmpty, asked.isEmpty else { return "a refused call changed something" }
        for call in ["project", "theme", "permissions"] { guard case .success = bridge.call(call, [:]) else { return "\(call) needs no permission" } }
        guard case .success(let info) = bridge.call("project", [:]), (info as? [String: Any])?["key"] as? String == "PRJ" else { return "project info" }
        guard case .failure = bridge.call("disk.read", [:]) else { return "an unknown call ran" }
        guard !bridge.may(event: "taskChanged"), !bridge.may(event: "fileSaved"), bridge.may(event: "agentStopped"), !bridge.may(event: "other") else { return "events without permissions" }

        // granted: each call works, as the plugin
        guard wait({ await m.confirm(PluginReview(kind: .permissions, plugin: p, existing: nil), allow: true, replace: false, grant: Set(all + ["disk:everything"])) }) == .some(nil),
              m.granted(p.id) == Set(all) else { return "granting: \(m.granted(p.id))" }
        guard case .success(let added) = bridge.call("tasks.add", ["title": "From a panel", "detail": "d"]), (added as? [String: Any])?["id"] as? String == "PRJ-1",
              let t = store.projects[0].tasks.first, t.status == .inbox, t.source == "From plugin Panes", t.activity.first?.who == "plugin · Panes" else { return "tasks.add" }
        guard case .success(let list) = bridge.call("tasks.list", [:]), (list as? [[String: Any]])?.first?["title"] as? String == "From a panel" else { return "tasks.list" }
        guard case .success = bridge.call("tasks.setStatus", ["id": "PRJ-1", "status": "done"]), store.projects[0].tasks[0].status == .done,
              store.projects[0].tasks[0].activity.last?.who == "plugin · Panes" else { return "tasks.setStatus" }
        for (args, what) in [(["id": "PRJ-1", "status": "nope"], "a status"), (["id": "PRJ-9", "status": "done"], "a task"), (["id": "PRJ-1", "status": "inbox"], "inbox")] {
            guard case .failure = bridge.call("tasks.setStatus", args) else { return "tasks.setStatus took a wrong \(what)" }
        }
        guard case .failure = bridge.call("tasks.add", ["title": " "]), case .failure = bridge.call("tasks.add", ["title": "x", "status": "nope"]) else { return "tasks.add took a bad task" }
        guard case .success = bridge.call("files.open", ["path": "src/main.swift", "line": 3]), opened == [folder.appendingPathComponent("src/main.swift").standardizedFileURL.path] else { return "files.open: \(opened)" }
        for path in ["../outside.txt", "link.txt", "src", folder.deletingLastPathComponent().appendingPathComponent("outside.txt").path, "src/../../outside.txt", "nope.txt"] {
            guard case .failure = bridge.call("files.open", ["path": path]) else { return "files.open opened \(path)" }
        }
        guard opened.count == 1 else { return "files.open opened more" }
        // terminal:run: asks for each line, runs nothing refused, remembers only what it is told to
        guard case .failure = bridge.call("terminal.run", ["line": "echo hi"]), asked == ["echo hi"], ran.isEmpty else { return "terminal.run ran a refused line" }
        answer = .once
        guard case .success = bridge.call("terminal.run", ["line": "echo hi"]), asked.count == 2, ran == ["echo hi"] else { return "terminal.run once" }
        answer = .always
        guard case .success = bridge.call("terminal.run", ["line": "echo hi"]), asked.count == 3, case .success = bridge.call("terminal.run", ["line": "echo hi"]),
              asked.count == 3, ran.count == 3 else { return "terminal.run did not remember the line" }
        guard case .success = bridge.call("terminal.run", ["line": "echo hi "]), asked.count == 3 else { return "a line is compared without its outer spaces" }
        answer = .no
        guard case .failure = bridge.call("terminal.run", ["line": "echo hi; rm -rf ~"]), asked.count == 4 else { return "a longer line passed as the allowed one" }
        for bad in ["echo a\necho b", "echo \u{1b}[2J", ""] {
            guard case .failure = bridge.call("terminal.run", ["line": bad]), asked.count == 4 else { return "terminal.run took \(bad.debugDescription)" }
        }
        guard bridge.may(event: "taskChanged"), bridge.may(event: "fileSaved") else { return "events with permissions" }
        // taking terminal:run back forgets the remembered line too
        m.disallowCommands(m.plugins.first { $0.name == "panes" }!)
        guard m.granted(p.id) == Set(all).subtracting(["terminal:run"]), !m.lineAllowed(p.id, "echo hi") else { return "disallowing" }

        // turned off: everything refused, panels gone, built-ins as they were
        m.setOn(m.plugins.first { $0.name == "panes" }!, false)
        guard case .failure = bridge.call("tasks.list", [:]), m.granted(p.id).isEmpty else { return "a plugin that is off kept its grants" }
        guard !TabEntry.registry.all.contains(where: { $0.tab == tab }), TabEntry.shown(tab, in: elsewhere).tab == .overview,
              !OverviewCardEntry.registry.all.contains(where: { $0.id == "panes/n" }), MountedPanel.paneButtons(for: elsewhere).isEmpty,
              TabEntry.registry.all.map(\.tab) == ProjectTab.allCases, OverviewCardEntry.registry.all.count == 6 else { return "a plugin's panels did not leave" }
        m.setOn(m.plugins.first { $0.name == "panes" }!, true)
        guard TabEntry.registry.all.last?.tab == tab else { return "turned on again, its tab did not come back" }

        // a project's plugin: its tab only in its project, and only once trusted
        let projDir = PluginManager.projectFolder(folder.path).appendingPathComponent("local")
        write(projDir, "plugin.json", #"{"name":"local","panels":[{"id":"x","where":"tab","title":"X","icon":"bolt","page":"x.html"}]}"#)
        write(projDir, "x.html", "x")
        m.projects = [project]
        m.reload()
        let local = ProjectTab.plugin("local", "x")
        guard !TabEntry.registry.all.contains(where: { $0.tab == local }) else { return "an untrusted project plugin added a tab" }
        guard let lp = m.plugins.first(where: { $0.name == "local" }),
              wait({ await m.confirm(PluginReview(kind: .trust, plugin: lp, existing: nil), allow: false, replace: false) }) == .some(nil),
              TabEntry.tabs(of: project.id).contains(where: { $0.tab == local }), !TabEntry.tabs(of: elsewhere).contains(where: { $0.tab == local }) else { return "a project plugin's tab" }
        m.projects = []
        m.reload()

        // an update that asks for more keeps the old grant until the owner ticks the new one
        let src = base.appendingPathComponent("upd-src")
        func commit(_ message: String) -> Bool {
            PluginInstaller.git(["add", "-A"], in: src).ok
                && PluginInstaller.git(["-c", "user.name=Check", "-c", "user.email=check@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", message], in: src).ok
        }
        write(src, "plugin.json", #"{"name":"upd","version":"1.0.0","permissions":["tasks:read"],"panels":[{"id":"a","where":"tab","title":"A","icon":"bolt","page":"a.html"}]}"#)
        write(src, "a.html", "a")
        guard PluginInstaller.git(["init", "-q"], in: src).ok, commit("one") else { return "a test repository" }
        let clone = PluginInstaller.incoming(in: m.folder)
        guard PluginInstaller.clone(src.path, to: clone) == nil else { return "clone" }
        let cloned = Plugin.load(clone, scope: .user)
        guard wait({ await m.confirm(PluginReview(kind: .install(clone: clone), plugin: cloned, existing: nil), allow: false, replace: false, grant: ["tasks:read"]) }) == .some(nil),
              let u = m.plugins.first(where: { $0.name == "upd" }), m.granted(u.id) == ["tasks:read"] else { return "installing with a grant" }
        write(src, "plugin.json", #"{"name":"upd","version":"1.1.0","permissions":["tasks:read","tasks:write","network"],"panels":[{"id":"a","where":"tab","title":"A","icon":"bolt","page":"a.html"}]}"#)
        guard commit("two"), case .success(let r?) = wait({ await m.prepareUpdate(u) }), r.existing?.manifest?.permissions == ["tasks:read"],
              r.plugin.manifest?.permissions.count == 3 else { return "fetching the update" }
        guard wait({ await m.confirm(r, allow: false, replace: false) }) == .some(nil), let u2 = m.plugins.first(where: { $0.name == "upd" }),
              u2.manifest?.version == "1.1.0", m.granted(u2.id) == ["tasks:read"] else { return "the update granted what it added: \(m.granted(u.id))" }
        let ub = PluginBridge(panel: MountedPanel(plugin: u2.id, name: "upd", title: "upd", folder: u2.folder, panel: u2.panels[0], project: nil), project: project.id, store: store, manager: m)
        guard case .success = ub.call("tasks.list", [:]), case .failure = ub.call("tasks.add", ["title": "x"]) else { return "after the update, the old grant" }
        guard wait({ await m.confirm(PluginReview(kind: .permissions, plugin: u2, existing: nil), allow: false, replace: false, grant: ["tasks:read", "tasks:write"]) }) == .some(nil),
              m.granted(u2.id) == ["tasks:read", "tasks:write"], case .success = ub.call("tasks.add", ["title": "x"]) else { return "accepting the new permission" }
        // a plugin in a folder of a repository, as the public index lists the samples: installed without the rest
        write(src, "plugins/sub/plugin.json", #"{"name":"sub"}"#)
        guard commit("three") else { return "third commit" }
        let mono = PluginInstaller.incoming(in: m.folder)
        guard PluginInstaller.clone(src.path, to: mono) == nil, let sub = PluginInstaller.subfolder(mono, "plugins/sub") else { return "a repository's folder" }
        guard wait({ await m.confirm(PluginReview(kind: .install(clone: sub), plugin: Plugin.load(sub, scope: .user), existing: nil), allow: false, replace: false) }) == .some(nil),
              let installed = m.plugins.first(where: { $0.name == "sub" }), !installed.git, installed.folder.lastPathComponent == "sub",
              !PluginInstaller.exists(mono) else { return "installing a repository's folder" }
        try? fm.createSymbolicLink(at: src.appendingPathComponent("away"), withDestinationURL: base)
        guard PluginInstaller.subfolder(src, "away") == nil, PluginInstaller.subfolder(src, "away/proj") == nil, PluginInstaller.subfolder(src, "a.html") == nil,
              PluginInstaller.subfolder(base, "proj/src") != nil else { return "a subfolder that is a file or leads out" }
        return nil
    }

    // MARK: a real web view

    /// A port on 127.0.0.1 that counts the connections made to it.
    private final class Listener {
        let fd: Int32
        private(set) var port: UInt16 = 0
        init?() {
            fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return nil }
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let ok = withUnsafeMutablePointer(to: &addr) { a in
                a.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) == 0 && listen(fd, 64) == 0 && getsockname(fd, $0, &len) == 0 }
            }
            guard ok else { close(fd); return nil }
            port = UInt16(bigEndian: addr.sin_port)
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        }
        /// Connections taken so far, each closed at once so the page does not wait on it.
        private(set) var count = 0
        /// Takes what came in, and returns the count.
        @discardableResult func take() -> Int {
            while case let c = accept(fd, nil, nil), c >= 0 { count += 1; close(c) }
            return count
        }
        deinit { close(fd) }
    }

    @MainActor private static func panelWeb(_ base: URL) -> String? {
        guard let listener = Listener() else { return "web: no port to listen on" }
        let leak = "http://127.0.0.1:\(listener.port)"
        let prefs = Preferences(file: base.appendingPathComponent("web-settings.json"))
        let m = PluginManager(home: base.appendingPathComponent("web"), prefs: prefs, registry: CommandRegistry())
        let dir = m.folder.appendingPathComponent("webcheck")
        write(dir, "plugin.json", #"{"name":"webcheck","title":"Web Check","permissions":["tasks:read","tasks:write","network"],"panels":[{"id":"p","where":"tab","title":"P","icon":"bolt","page":"p/e2e.html"}]}"#)
        write(dir, "p/e2e.html", """
        <!doctype html><html><head><meta charset="utf-8">
        <link rel="preconnect" href="\(leak)"><link rel="dns-prefetch" href="\(leak)"><link rel="prefetch" href="\(leak)/prefetch">
        <link rel="stylesheet" href="\(leak)/style.css">
        <style>body { background: url(\(leak)/bg.png); } @font-face { font-family: leak; src: url(\(leak)/font.woff); }</style>
        </head><body style="font-family: leak">x
        <img src="\(leak)/img.png"><iframe src="\(leak)/frame"></iframe><video src="\(leak)/v.mp4" preload="auto"></video>
        <form id="f" action="\(leak)/form" method="post"></form>
        <script src="e2e.js"></script></body></html>
        """)
        write(dir, "p/e2e.js", """
        window.results = { events: 0, stops: 0, saves: 0 };
        const leak = '\(leak)';
        const tryIt = async (name, f) => { try { const v = await f(); results[name] = 'ok:' + JSON.stringify(v).slice(0, 300); } catch (e) { results[name] = 'error:' + ((e && e.message) || e); } };
        (async () => {
          architect.on('taskChanged', () => { results.events++; });
          architect.on('agentStopped', () => { results.stops++; });
          architect.on('fileSaved', () => { results.saves++; });
          await tryIt('list', () => architect.tasks.list());
          await tryIt('run', () => architect.terminal.run('echo hi'));
          await tryIt('fetch', () => fetch(leak + '/fetch').then((r) => r.status));
          await tryIt('xhr', () => new Promise((ok, no) => { const x = new XMLHttpRequest(); x.open('GET', leak + '/xhr'); x.onload = () => ok(x.status); x.onerror = () => no(new Error('xhr failed')); x.send(); }));
          await tryIt('ws', () => new Promise((ok, no) => { const w = new WebSocket('ws://127.0.0.1:\(listener.port)/ws'); w.onopen = () => ok('open'); w.onerror = () => no(new Error('ws failed')); }));
          try { navigator.sendBeacon(leak + '/beacon', 'x'); } catch (e) {}
          try { new EventSource(leak + '/es'); } catch (e) {}
          import(leak + '/mod.js').catch(() => {});
          try { new Worker(leak + '/w.js'); } catch (e) {}
          await tryIt('file', () => fetch('file:///etc/hosts').then((r) => r.text()));
          await tryIt('link', () => fetch('out.txt').then((r) => r.status));
          await tryIt('traversal', () => fetch('%2e%2e/%2e%2e/outside.txt').then((r) => r.status));
          await tryIt('other', () => fetch('architect-plugin://other/p/e2e.html').then((r) => r.status));
          results.rtc = typeof RTCPeerConnection;
          results.open = String(window.open(leak + '/open'));
          const f = document.createElement('iframe'); document.body.appendChild(f);
          results.frameRtc = typeof f.contentWindow.RTCPeerConnection;
          await tryIt('frameCall', () => f.contentWindow.webkit.messageHandlers.architect.postMessage({ call: 'tasks.list', args: {} }));
          try { document.getElementById('f').submit(); } catch (e) {}
          results.bg = getComputedStyle(document.documentElement).getPropertyValue('--arch-bg').trim();
          await tryIt('add', () => architect.tasks.add({ title: 'from the page' }));
          results.done = true;
          setTimeout(() => { location.href = leak + '/nav'; }, 10);
        })();
        """)
        write(base, "web/outside.txt", "secret")
        try? FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("p/out.txt"), withDestinationURL: base.appendingPathComponent("web/outside.txt"))
        m.reload()
        guard let p = m.plugins.first(where: { $0.name == "webcheck" }), p.panels.count == 1,
              Self.await({ await m.confirm(PluginReview(kind: .permissions, plugin: p, existing: nil), allow: false, replace: false, grant: ["tasks:read"]) }) == .some(nil),
              m.granted(p.id) == ["tasks:read"] else { return "web: the plugin" }
        let store = Store()
        store.projects = [Project(name: "web", path: base.path, key: "WEB")]
        let mounted = MountedPanel(plugin: p.id, name: p.name, title: p.title, folder: p.folder, panel: p.panels[0], project: nil)

        func open(network: Bool) -> (PanelWeb, [String: Any]?) {
            let web = PanelWeb(bridge: PluginBridge(panel: mounted, project: store.projects[0].id, store: store, manager: m), network: network, palette: .architectDark)
            var results: [String: Any]?
            spin(15) {
                listener.take()
                web.view.evaluateJavaScript("JSON.stringify(window.results && window.results.done ? window.results : null)") { v, _ in
                    if let s = v as? String { results = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] }
                }
                return results != nil
            }
            return (web, results)
        }
        let (web, results) = open(network: false)
        guard let r = results else { return "web: the page did not finish (no results)" }
        // anything on its way to the port gets a moment to arrive
        spin(2) { listener.take(); return false }
        let leaked = listener.take()
        func text(_ k: String) -> String { r[k] as? String ?? "(none)" }
        guard text("list").hasPrefix("ok:["), text("add").hasPrefix("error:Not allowed"), text("run").hasPrefix("error:Not allowed") else {
            return "web: granted list \(text("list")), refused add \(text("add")), run \(text("run"))"
        }
        guard leaked == 0 else { return "web: \(leaked) connection(s) reached the network without the grant: \(r)" }
        guard text("fetch").hasPrefix("error:"), text("xhr").hasPrefix("error:"), text("ws").hasPrefix("error:"), text("file").hasPrefix("error:") else { return "web: a load succeeded: \(r)" }
        guard text("link") == "ok:403", text("other").hasPrefix("error:") || text("other") == "ok:403", !text("traversal").hasPrefix("ok:200") else {
            return "web: link \(text("link")), other \(text("other")), traversal \(text("traversal"))"
        }
        guard text("rtc") == "undefined", text("frameRtc") == "undefined", text("open") == "null", text("frameCall").hasPrefix("error:") else { return "web: rtc, windows or frames: \(r)" }
        guard text("bg") == Palette.architectDark.css["bg"] else { return "web: theme colour \(text("bg"))" }
        guard web.view.url?.absoluteString == "architect-plugin://webcheck/p/e2e.html" else { return "web: the page went to \(web.view.url?.absoluteString ?? "nothing")" }
        // the theme follows, and a change to the tasks arrives as an event
        web.use(.architectLight)
        var bg = "", events = 0
        store.acting(as: "check") { store.projects[0].tasks.append(TaskItem(title: "an event")) }
        spin(5) {
            web.view.evaluateJavaScript("[getComputedStyle(document.documentElement).getPropertyValue('--arch-bg').trim(), window.results.events]") { v, _ in
                if let a = v as? [Any] { bg = a[0] as? String ?? ""; events = (a[1] as? NSNumber)?.intValue ?? 0 }
            }
            return bg == Palette.architectLight.css["bg"] && events > 0
        }
        guard bg == Palette.architectLight.css["bg"], events > 0 else { return "web: theme change \(bg), events \(events)" }
        // an agent that stops in the project arrives; a saved file does not, without files:read
        NotificationCenter.default.post(name: HookServer.received, object: nil, userInfo: ["hook_event_name": "Stop", "cwd": base.path])
        NotificationCenter.default.post(name: PanelWeb.fileSaved, object: nil, userInfo: ["path": base.appendingPathComponent("web/outside.txt").path])
        var heard: [Int] = []
        spin(5) {
            web.view.evaluateJavaScript("[window.results.stops, window.results.saves]") { v, _ in heard = (v as? [NSNumber])?.map(\.intValue) ?? [] }
            return heard.first ?? 0 > 0
        }
        spin(0.5) { false }
        guard heard == [1, 0] else { return "web: agent stopped and file saved events \(heard)" }

        // the same page with network granted does reach the port: the count above can see a leak
        let (control, controlResults) = open(network: true)
        spin(2) { listener.take(); return false }
        let reached = listener.take() - leaked
        _ = control
        guard controlResults != nil, reached > 0 else { return "web: with network granted nothing reached the port, so the check cannot see a leak: \(controlResults ?? [:])" }
        return nil
    }
}
