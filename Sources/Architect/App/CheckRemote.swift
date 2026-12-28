import AppKit
import SwiftTerm
import SwiftUI

extension Check {
    /// A debug build of the Windows app (`windows/src-tauri/target/debug/architect`), to check against the real one:
    /// `ARCHITECT_CHECK_PC=<it> ARCHITECT_LINK_LOCAL=1 swift run Architect --check` does only that.
    static let pcApp = ProcessInfo.processInfo.environment["ARCHITECT_CHECK_PC"]

    @MainActor static func remote(_ home: String) -> String? {
        let key = RemoteKey("ab12", "P/1"), copied = RemoteKey("cd34", "P/1")
        guard RemoteKey(text: key.text) == key, key.text == "pc:ab12/P/1", RemoteKey(text: "pc:ab12/")?.project == "", RemoteKey(text: "pc:/x") == nil,
              RemoteKey(text: UUID().uuidString) == nil, UUID(uuidString: key.text) == nil else { return "keys" }
        guard key.uuid == RemoteKey("ab12", "P/1").uuid, key.uuid != copied.uuid else { return "the browser's tabs of a project" }
        if let e = farPaths() ?? farEdits() { return e }
        guard BrowserServer(name: "vite", port: 5173, here: 15173).label == "vite :5173, here :15173", BrowserServer(name: "vite", port: 5173, here: 5173).label == "vite :5173" else { return "server labels" }
        if let e = continuing(home) { return e }
        guard LinkHelper.program != nil else { if pcApp != nil { return "architect-link is not built" }; print("  architect-link is not built, so nothing was connected"); return nil }

        let suite = "architect-check-" + UUID().uuidString
        Remote.defaults = UserDefaults(suiteName: suite)!
        var active = true
        Remote.isActive = { active }
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let helper = Remote.shared.helper
        if let e: String = wait({ do { try await helper.start(); return try await LinkClient.ask(["op": "list"])["computers"] as? [Any] == nil ? "no list" : "" } catch { return "\(error)" } }), !e.isEmpty { return "helper: \(e)" }
        guard let pcApp else { return nil }

        // The PC: the Windows app on data of its own, its owner starting to pair.
        let pc = URL(fileURLWithPath: (realpath(home, nil).map { String(cString: $0) } ?? home) + "/pc"), demo = pc.deletingLastPathComponent().appendingPathComponent("pc-code/Demo"), said = Lines()
        prepare(demo.path, pc.path)
        try? #"[{"id":"P","name":"Demo","path":"\#(demo.path)","tasks":[{"id":"7A000000-0000-4000-8000-000000000001","title":"One","status":"inbox"}],"decisions":[],"later":7}]"#.write(to: pc.appendingPathComponent("projects.json"), atomically: true, encoding: .utf8)
        let drive = pc.appendingPathComponent("drive.js")
        try? #"""
        (async () => {
          const i = window.__TAURI_INTERNALS__.invoke;
          await i("remote_pair");
          i("drive_say", { text: JSON.stringify(await i("remote_state")) });
          setInterval(async () => {
            const demo = (await i("projects")).find((p) => p.id === "P"), mac = (await i("remote_state")).paired[0], said = demo.tasks[0].title;
            if (mac && said === "Share only Demo" && !mac.folders) await i("remote_access", { id: mac.id, folders: [demo.path] });
            if (mac && said === "Share everything" && mac.folders) await i("remote_access", { id: mac.id, folders: null });
          }, 300);
        })()
        """#.write(to: drive, atomically: true, encoding: .utf8)
        func start(_ script: Bool) -> Process {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: pcApp)
            p.environment = ProcessInfo.processInfo.environment.merging(["ARCHITECT_HOME": pc.path, "ARCHITECT_LINK_LOCAL": "1", "CLAUDE_CONFIG_DIR": pc.path + "/claude",
                                                                         "PATH": pc.path + "/bin:" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")]) { $1 }
            if script { p.environment?["ARCHITECT_DRIVE"] = drive.path }
            p.standardOutput = out
            out.fileHandleForReading.readabilityHandler = { said.add($0.availableData) }
            try? p.run()
            return p
        }
        var app = start(true)
        defer { app.terminate() }
        guard until(20, { said.json["offer"] is [String: Any] }), let offer = said.json["offer"] as? [String: Any], let number = offer["number"] as? String, let long = offer["code"] as? String else { return "the PC did not offer a number" }

        // Found on the network and paired by the six digits.
        let began = Date()
        let paired: String? = wait {
            do {
                let (first, stream) = try await LinkClient.open(["op": "look"])
                var found = first["found"] as? [[String: Any]] ?? []
                stream.waits(15)
                while !found.contains(where: { long.hasPrefix($0["id"] as? String ?? "-") }) {  // another one may be around
                    guard let next = await Task.detached(operation: { stream.line() }).value else { return "not found on the network" }
                    found = next["found"] as? [[String: Any]] ?? []
                }
                try await LinkClient.ask(["op": "pair", "id": found.compactMap { $0["id"] as? String }.first(where: long.hasPrefix) ?? "", "typed": number, "name": "Check Mac"])
                await Remote.shared.refresh()
                return ""
            } catch { return "\(error.localizedDescription)" }
        }
        guard paired == "" else { return "pairing: \(paired ?? "took too long")" }
        guard let c = Remote.shared.computers.first else { return "no computer after pairing: \(Remote.shared.problem ?? "")" }
        guard until(20, { c.store.projects.map(\.name) == ["Demo"] && c.state == .online }) else { return "its projects did not come (\(c.state))" }
        let time = Date().timeIntervalSince(began), far = c.far, store = c.store, terminals = c.terminals, root = store.projects[0].path
        guard root == "/pc:\(c.id)\(demo.path)", Remote.shared.computer(of: store.projects[0].id) === c else { return "its project here: \(root)" }
        /// What a paired computer answers; its work waits, so it is off the main thread as in the app.
        func off<T>(_ work: @escaping @Sendable () -> T) -> T? { wait { await Task.detached { work() }.value } }
        func saved() -> [[String: Any]] { (try? JSONSerialization.jsonObject(with: Data(contentsOf: pc.appendingPathComponent("projects.json")))) as? [[String: Any]] ?? [] }
        func task(_ key: String) -> String? { (saved().first?["tasks"] as? [[String: Any]])?.first?[key] as? String }

        // The board, both ways, also when both sides change at the same time.
        store.projects[0].tasks[0].title = "One, from the Mac"
        guard until(10, { task("title") == "One, from the Mac" }), saved()[0]["later"] as? Int == 7 else { return "a change here did not get there: \(saved())" }
        store.projects[0].tasks[0].title = "Both"
        far.send("far_projects", ["have": [:], "roll": false, "edits": ["P": ["{": ["tasks": ["[": ["set": ["7A000000-0000-4000-8000-000000000001": ["{": ["detail": ["=": "From the PC"]]]]]]]]]])
        guard until(10, { store.projects[0].tasks[0].detail == "From the PC" && store.projects[0].tasks[0].title == "Both" && task("title") == "Both" && task("detail") == "From the PC" }) else {
            return "two changes at once: \(store.projects[0].tasks[0]), \(saved())"
        }

        // Its files and git.
        if let e = off({ files(root) }) ?? "files took too long" { return e }

        // A terminal there, and Claude started on a task: a script stands in for it.
        let project = store.projects[0], id = "11111111-2222-4333-8444-555555555555"
        _ = terminals.view(for: id, project: project.id, root: root, cwd: root, attachNow: true)
        func shown(_ id: String) -> String { String(decoding: terminals.view(for: id, project: project.id, root: root, cwd: root).getBufferAsData(), as: UTF8.self) }
        terminals.view(for: id, project: project.id, root: root, cwd: root).send(txt: "echo $((40+2))õ; python3 -m http.server 18765 --bind 127.0.0.1\r")
        guard until(15, { shown(id).contains("42õ") }) else { return "its terminal printed: \(shown(id))" }
        guard until(10, { terminals.sessions(of: project.id).contains { $0.id == id } }) else { return "its terminal is not listed" }
        // Another window takes one: this one's view may change, and the terminal keeps the size it has there.
        let lent = "11111111-2222-4333-8444-555555555556"
        let view = terminals.view(for: lent, project: project.id, root: root, cwd: root, attachNow: true)
        view.send(txt: "echo $((40+3))\r")
        guard until(15, { shown(lent).contains("43") }) else { return "a second terminal printed: \(shown(lent))" }
        var other = Data()
        let channel = far.channel { data in DispatchQueue.main.async { other.append(data) } }
        far.send("attach_terminal", ["id": lent, "cols": 91, "rows": 31, "output": channel.argument])
        guard until(10, { terminals.taken.contains(lent) }) else { return "a terminal shown elsewhere is not marked so" }
        view.terminalDelegate?.sizeChanged(source: view, newCols: 50, newRows: 10)
        far.send("write_terminal", ["id": lent, "data": "stty size\r"])
        func heard() -> String { String(decoding: other, as: UTF8.self) }
        guard until(10, { heard().contains("31 91") || heard().contains("10 50") }), !heard().contains("10 50") else { return "the size of a terminal shown elsewhere: \(heard().suffix(200))" }
        far.close(channel: channel.id)
        far.send("close_terminal", ["id": lent])
        guard let sent = terminals.startClaude(in: project, prompt: "never typed \"there\"", with: "/work", name: "One", task: project.tasks[0].id) else { return "send to dev" }
        guard until(20, { shown(sent).replacingOccurrences(of: "\n", with: "").contains("get_task") }), shown(sent).contains("/work Do task"), !shown(sent).contains("never typed") else { return "Claude there got: \(shown(sent))" }
        guard FileManager.default.fileExists(atPath: demo.path + "/.claude/settings.local.json") else { return "the project was not connected to Claude Code" }

        // Its servers, in this Mac's browser. This Mac is also the PC here, so the port is taken and gets another number.
        guard until(15, { off { RuntimeScan.snapshot(roots: [root], sessions: []).contains { $0.ports == [18765] } } == true }) else { return "its server is not in Runtime" }
        let there: String? = wait { await c.address(URL(string: "http://localhost:18765/x?y")!).absoluteString }
        guard there == "http://localhost:28765/x?y" else { return "an address of the PC led to \(there ?? "nothing")" }
        let answer: Int? = wait { ((try? await URLSession.shared.data(from: URL(string: "http://localhost:28765/")!))?.1 as? HTTPURLResponse)?.statusCode ?? 0 }
        guard answer == 200 else { return "its page: \(answer ?? 0)" }
        let calls = Date()
        _ = off { for _ in 0..<50 { _ = far.stat([demo.path]) } }
        let speed = Date().timeIntervalSince(calls) * 20

        if let shots = ProcessInfo.processInfo.environment["ARCHITECT_CHECK_SHOTS"] { looks(c, shots) }

        // A project of this Mac goes on there: it gets the project with git.
        let served = Process()
        served.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        served.arguments = ["daemon", "--export-all", "--listen=127.0.0.1", "--port=19418", "--base-path=\(home)", home]
        served.standardError = FileHandle.nullDevice
        try? served.run()
        defer { served.terminate() }
        _ = until(1) { false }
        let code = pc.appendingPathComponent("code")
        try? FileManager.default.createDirectory(at: code, withIntermediateDirectories: true)
        let moved = Project(name: "Moved", path: "/none", tasks: [TaskItem(title: "Goes along", status: .ready)])
        let took: String? = wait {
            do { try await c.take(moved, remote: "git://127.0.0.1:19418/continue-origin.git", branch: "work", parent: code.path, board: true); return "" } catch { return error.localizedDescription }
        }
        guard took == "", store.projects.map(\.name) == ["Demo", "Moved"], store.projects[1].tasks.map(\.title) == ["Goes along"], Remote.shared.continued?.project == moved.id,
              FileManager.default.fileExists(atPath: code.appendingPathComponent("Moved/a").path), Remote.project == store.projects[1].id else { return "continue: \(took ?? "too long"), \(store.projects.map(\.name))" }
        store.moveProject(store.projects[1].id, by: -1)
        guard until(10, { saved().compactMap { $0["name"] as? String } == ["Moved", "Demo"] }) else { return "the order of the projects: \(store.projects.map(\.name)), \(saved().compactMap { $0["name"] as? String })" }

        if let e = limited(c, demo.path, pc.path, off: { work in off(work) ?? "took too long" }) { return "only some folders: \(e)" }

        // The app there ends and starts again; meanwhile nobody is at this Mac, but a change was made. Its terminals go on.
        active = false
        app.terminate()
        guard until(20, { c.state != .online }) else { return "a lost connection was not noticed" }
        guard off({ Far.sure { CodeFiles.isFolder(root) } == nil }) == true else { return "a file that can't be asked for is not a missing one" }
        app.waitUntilExit()
        let demoAt = store.projects.firstIndex { $0.name == "Demo" }!
        store.projects[demoAt].tasks[0].title = "While it was away"
        app = start(false)
        guard until(60, { c.state == .online }) else { return "did not connect again" }
        guard until(10, { ((saved().last?["tasks"] as? [[String: Any]])?.first?["title"] as? String) == "While it was away" }) else { return "a change made without a connection: \(saved())" }
        active = true
        c.show()
        guard until(15, { shown(id).contains("42õ") }) else { return "its terminal after reconnecting: \(shown(id))" }

        store.removeProject(store.projects.first { $0.name == "Moved" }!.id)
        guard until(10, { store.projects.map(\.name) == ["Demo"] && saved().count == 1 }) else { return "removing a project there" }
        _ = wait { _ = try? await far.ask("stop_terminals") }
        let removed: Bool? = wait { await Remote.shared.remove(c); return Remote.shared.computers.isEmpty && Remote.selected == nil }
        guard removed == true else { return "removing it" }
        if let shots = ProcessInfo.processInfo.environment["ARCHITECT_CHECK_SHOTS"] { settings(shots + "/remote-settings-none.png") }
        print(String(format: "  paired and its projects here in %.1fs, a call takes %.1f ms", time, speed))
        return nil
    }

    /// The owner there gives this Mac only one project's folder, and everything again: the script there does that when
    /// the task's title says so, which this Mac may still change.
    @MainActor private static func limited(_ c: RemoteComputer, _ demo: String, _ data: String, off: (@escaping @Sendable () -> String?) -> String?) -> String? {
        let store = c.store, far = c.far
        func say(_ title: String) { if let i = store.projects.firstIndex(where: { $0.name == "Demo" }) { store.projects[i].tasks[0].title = title } }
        say("Share only Demo")
        guard until(20, { c.limited && c.state == .online && store.projects.map(\.name) == ["Demo"] }) else { return "sees \(store.projects.map(\.name)), \(c.state)" }
        let project = store.projects[0], root = project.path
        guard TabEntry.tabs(of: project.id).map(\.tab) == [.overview, .tasks, .code, .decisions, .architecture], c.terminals.sessions.isEmpty || until(5, { c.terminals.sessions.isEmpty }) else { return "what is offered" }
        guard c.terminals.startClaude(in: project, prompt: "x") == nil else { return "Claude was started" }
        let files: String? = off {
            guard case .text(let text) = CodeFiles.read(root + "/win.txt"), case .saved = CodeFiles.save(text + "ten\r\n", to: root + "/win.txt", base: text) else { return "its files" }
            guard CodeFiles.list(root).contains(where: { $0.name == "src" }), Git.state(in: root)?.branch == "main", Git.recent(in: root) != nil else { return "reading its git" }
            guard CodeChanges.load(in: root, branchPoint: false).all.contains(where: { $0.path == "win.txt" }), Git.hunks(of: root + "/win.txt", in: root).count > 0 else { return "its changes" }
            if let e = Git.stage(["win.txt"], in: root) ?? Git.unstage(["win.txt"], in: root) { return "staging: \(e)" }
            guard far.search("needle", in: FarPath.split(root)!.there, caseSensitive: true, regex: false).hits.count == 1, CodeFiles.candidates(in: root).contains("src/app.swift") else { return "searching" }
            guard case .success? = ArchScan.load(root) else { return "the architecture map" }
            // And nothing else, whatever this Mac asks.
            let out = "folder:" + data
            for (command, ask) in [("code_read", ["project": out, "path": "projects.json", "max": 9999]), ("code_list", ["project": out, "dir": "", "hidden": [String]()]), ("code_read", ["project": "folder:" + demo, "path": ".git/config", "max": 9999]),
                                   ("list_terminals", [:]), ("folders", [:]), ("projects", [:]), ("runtime", ["id": "P"]), ("far_git", ["folder": demo, "args": ["config", "--list"]]),
                                   ("far_terminal", ["id": UUID().uuidString, "project": "P", "name": "x", "folder": demo, "connect": false, "cols": 80, "rows": 24, "output": "__CHANNEL__:7"]),
                                   ("far_projects", ["have": [:], "roll": false, "edits": ["P": ["{": ["worktree": ["=": "/"]]]]])] as [(String, [String: Any])] {
                if (try? far.call(command, ask)) != nil { return "\(command) was answered" }
            }
            return ""
        }
        guard files == "" else { return files }
        let port: String? = wait { do { _ = try await LinkClient.open(["op": "open", "id": c.id, "ask": ["op": "port", "port": 18765]]); return "it answered" } catch { return error.localizedDescription.contains("only folders") ? "" : error.localizedDescription } }
        guard port == "" else { return "a web server was reached: \(port ?? "")" }
        if let shots = ProcessInfo.processInfo.environment["ARCHITECT_CHECK_SHOTS"] { looks(c, shots + "/some") }
        say("Share everything")
        return until(20, { !c.limited && c.state == .online && store.projects.map(\.name) == ["Moved", "Demo"] }) ? nil : "everything again: \(store.projects.map(\.name))"
    }

    /// Writes a picture of a view, from a window outside the screen.
    @MainActor private static func picture(_ view: some View, _ size: NSSize, _ file: String) {
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: 0), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        w.setFrameOrigin(NSPoint(x: -6000, y: 0))
        w.orderFrontRegardless()
        _ = until(3) { false }
        // Web pages stay empty in it.
        if let v = w.contentView, let bits = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: bits)
            try? bits.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
        }
        w.close()
    }

    /// Settings › Remote access.
    @MainActor private static func settings(_ file: String) {
        let section = SettingsSection.fixed.first { $0.id == "remote" }!
        picture(SettingsSectionView(section: section, project: nil, projectName: nil).background(Theme.bg), NSSize(width: 740, height: 340), file)
    }

    /// Pictures of the Mac's side: the sidebar with each tab of the project.
    @MainActor private static func looks(_ c: RemoteComputer, _ folder: String) {
        let browser = BrowserModel(store: { _ in .nonPersistent() }), code = CodeModel(), disk = DiskModel(), runs = RunsModel(), id = c.store.projects[0].id
        Remote.shared.browser = browser
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for tab in TabEntry.tabs(of: id).map(\.tab) {
            let side = VStack(alignment: .leading) { RemoteSection(computer: c, tab: .constant(tab)); Spacer() }.padding(8).frame(width: 250)
            picture(HStack(spacing: 0) { side; RemoteView(computer: c, project: id, tab: .constant(tab)) }.background(Theme.window)
                .environmentObject(browser).environmentObject(code).environmentObject(disk).environmentObject(runs), NSSize(width: 1300, height: 760), "\(folder)/remote-\(tab.description).png")
        }
        let choice = FolderChoice(title: "Add a project on \(c.name)", button: "Add This Folder") { _ in }
        picture(FolderPicker(computer: c, choice: choice), NSSize(width: 560, height: 480), "\(folder)/remote-folder.png")
        picture(PairView(), NSSize(width: 520, height: 420), "\(folder)/remote-pair.png")
        settings("\(folder)/remote-settings.png")
    }

    /// Paths of a paired computer as this Mac writes them.
    private static func farPaths() -> String? {
        for (there, here, native) in [(#"C:\code\app"#, "/pc:ab/C:/code/app", #"C:\code\app"#), ("c:/code/", "/pc:ab/C:/code", #"C:\code"#), (#"C:\"#, "/pc:ab/C:", #"C:\"#),
                                      (#"\\nas\share\x"#, #"/pc:ab/\\nas/share/x"#, #"\\nas\share\x"#), ("/tmp/x", "/pc:ab/tmp/x", "/tmp/x")] {
            guard FarPath.here(there, on: "ab") == here, FarPath.native(here) == native, FarPath.here(FarPath.split(here)!.there, on: "ab") == here else {
                return "paths: \(there) is \(FarPath.here(there, on: "ab")), \(FarPath.native(here))"
            }
        }
        return FarPath.split("/Users/me") == nil && "/pc:ab/C:/x".abbreviatingHome == #"C:\x"# ? nil : "paths of this Mac"
    }

    /// Edits make one project of another, and say nothing when nothing changed.
    private static func farEdits() -> String? {
        let one = ["id": "1", "title": "a"], two = ["id": "2", "title": "b"], three = ["id": "3", "title": "c"]
        let old: [String: Any] = ["id": "P", "name": "x", "gone": 1, "tasks": [one, two], "log": ["a"], "words": ["a", "b"], "none": [Any]()]
        let new: [String: Any] = ["id": "P", "name": "y", "tasks": [three, ["id": "2", "title": "B"]], "log": ["a", "b"], "words": ["b"], "none": [one]]
        guard FarProjects.edit(old, old) == nil, let e = FarProjects.edit(old, new) as? [String: Any], let made = FarProjects.apply(e, to: old) as? NSDictionary, made.isEqual(to: new) else {
            return "edits: \(FarProjects.edit(old, new) ?? "nothing")"
        }
        // Only what changed goes over, so another change at the same time stays.
        var other = old
        other["tasks"] = [one, two, ["id": "4", "title": "d"]]
        let both = (FarProjects.apply(e, to: other) as? [String: Any])?["tasks"] as? [[String: String]]
        return both?.compactMap { $0["title"] } == ["c", "B", "d"] ? nil : "edits of two at once: \(both ?? [])"
    }

    /// A repository with a Windows file, Claude's files and a session, and a stand-in for Claude that prints its arguments.
    private static func prepare(_ demo: String, _ pc: String) {
        func write(_ path: String, _ text: String) {
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? text.write(toFile: path, atomically: true, encoding: .utf8)
        }
        write(demo + "/win.txt", "one\r\ntwo\r\nthree\r\nfour\r\nfive\r\nsix\r\nseven\r\neight\r\n")
        write(demo + "/src/app.swift", "import Foundation\n\nfunc hello() {\n    print(\"needle\")\n}\n")
        write(demo + "/.gitignore", "build\n")
        write(demo + "/build/big.bin", String(repeating: "x", count: 3_000_000))
        write(demo + "/.claude/commands/ship.md", "---\ndescription: Ships it\n---\nAsk the tester.")
        write(demo + "/.claude/agents/tester.md", "---\nname: tester\nmodel: haiku\n---\nTests.")
        write(demo + "/.architect/architecture.json", #"{"nodes":[{"id":"web","name":"Web"},{"id":"api","name":"API","port":18765}],"edges":[{"from":"web","to":"api","label":"HTTP"}]}"#)
        write(pc + "/claude/commands/mine.md", "Mine.")
        write(pc + "/claude/projects/" + DiskScan.enc(demo) + "/5e551011-0000-4000-8000-000000000000.jsonl", #"{"type":"user","timestamp":"2026-01-02T03:04:05.678Z","message":{"content":"Do it"}}"# + "\n"
            + #"{"type":"assistant","timestamp":"2026-01-02T03:05:05.678Z","message":{"id":"m","model":"claude-x","usage":{"input_tokens":5,"output_tokens":7},"content":[{"type":"text","text":"Done"}]}}"# + "\n")
        write(pc + "/bin/claude", "#!/bin/sh\necho \"claude got: $*\"\n")
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pc + "/bin/claude")
        for args in [["init", "-q", "-b", "main"], ["add", "."], ["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "commit", "-qm", "First"], ["branch", "other"]] { _ = Git.run(args, in: demo) }
        write(demo + "/win.txt", "ONE\r\ntwo\r\nthree\r\nfour\r\nfive\r\nsix\r\nseven\r\nEIGHT\r\n")
    }

    /// The Code tab's calls and the other scans, on a project of a paired computer. Off the main thread.
    private static func files(_ root: String) -> String? {
        let win = root + "/win.txt", new = root + "/docs/new/a.txt"
        guard CodeFiles.list(root).map(\.name).contains("src"), CodeFiles.list(root + "/src").map(\.path) == [root + "/src/app.swift"] else { return "listing: \(CodeFiles.list(root))" }
        guard case .text(let text) = CodeFiles.read(win), text.hasPrefix("ONE\r\n"), CodeFiles.isFolder(root + "/src") == true, CodeFiles.isFolder(root + "/no") == nil, CodeFiles.size(win) == text.utf8.count else { return "reading: \(CodeFiles.read(win))" }
        guard case .saved(let at) = CodeFiles.save(text + "nine\r\n", to: win, base: text), at == CodeFiles.modified(win) else { return "saving" }
        guard case .conflict = CodeFiles.save("x", to: win, base: text) else { return "saving over a newer one" }
        if let e = CodeFiles.create(new, folder: false) ?? CodeFiles.rename(new, to: root + "/docs/new/b.txt") { return "a new file: \(e)" }
        guard CodeFiles.create(root + "/src/app.swift", folder: false) != nil, CodeFiles.isFolder(root + "/docs/new/b.txt") == false else { return "a new file in the way of another" }
        guard CodeFiles.candidates(in: root).contains("src/app.swift") else { return "the files to go to: \(CodeFiles.candidates(in: root))" }
        let hits = far(root).search("needle", in: FarPath.split(root)!.there, caseSensitive: true, regex: false).hits
        guard hits.count == 1, hits[0].line == 4, hits[0].text == "    print(\"needle\")" else { return "searching: \(hits)" }
        let state = Git.state(in: root), diff = Git.raw(["diff", "-U0", "--", "win.txt"], in: root).out
        guard state?.branch == "main", state?.worktrees.map(\.path) == [root], state?.branches.contains("other") == true else { return "branches: \(String(describing: state))" }
        guard Git.parseHunks(diff).count == 2 else { return "the changes of a Windows file: \(Git.parseHunks(diff)) in \(diff)" }
        guard Git.headText(of: win, in: root)?.hasPrefix("one\r\n") == true, CodeFiles.marks(in: root) != Marks(), Git.recent(in: root) != nil else { return "git: what HEAD has" }
        let list = CodeChanges.load(in: root, branchPoint: false)
        guard list.all.contains(where: { $0.path == "win.txt" }) else { return "changes: \(list)" }
        let items = ClaudeScan.scan(root), choices = SendWith.choices(in: root, config: "/none")
        guard items.map(\.id).sorted() == ["agent:tester", "command:/ship"], items.first(where: { $0.kind == .command })?.uses == ["agent:tester"] else { return "skills: \(items)" }
        guard choices.commands == ["/ship", "/mine"], choices.agents == ["tester"] else { return "send with: \(choices)" }
        guard case .success(let map)? = ArchScan.load(root), map.nodes.count == 2 else { return "the architecture map" }
        let (sessions, run) = far(root).runs("P")
        guard sessions.count == 1, let run, run.main.shown == 12, run.main.brief == "Do it", run.main.result == "Done", run.main.started != nil else { return "agent runs: \(sessions), \(String(describing: run))" }
        guard let disk = far(root).disk("P"), disk.contains(where: { $0.path == root + "/build" && $0.removal == .trash }) else { return "disk: \(far(root).disk("P") ?? [])" }
        return far(root).remove(disk[0], at: "/another") == nil ? "a row of an old scan was removed" : nil
    }

    private static func far(_ root: String) -> Far { Far.at(root)!.far }

    /// What "Continue on PC" finds in a repository, and its push.
    private static func continuing(_ home: String) -> String? {
        let dir = home + "/continue", origin = home + "/continue-origin.git", fm = FileManager.default
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        guard ContinueCheck.run(in: dir).blocked?.contains("not a git") == true else { return "continue: a folder without git" }
        func git(_ args: String...) -> Bool { Git.run(["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + args, in: dir).ok }
        func write(_ name: String, _ text: String) { try? text.write(toFile: dir + "/" + name, atomically: true, encoding: .utf8) }
        guard git("init", "-q", "-b", "work"), git("init", "-q", "--bare", origin) else { return "continue: git init" }
        write(".gitignore", ".env\nnode_modules\n"); write(".env", "SECRET=1"); write("a", "1")
        try? fm.createDirectory(atPath: dir + "/node_modules", withIntermediateDirectories: true)
        write("node_modules/x", "1")
        guard git("add", "."), git("commit", "-qm", "one") else { return "continue: commit" }
        guard ContinueCheck.run(in: dir).blocked?.contains("no remote") == true, git("remote", "add", "origin", origin) else { return "continue: without a remote" }
        var c = ContinueCheck.run(in: dir)
        guard c == ContinueCheck(remote: origin, branch: "work", blocked: nil, toPush: true, stay: [], ignored: [".env"]) else { return "continue: before the push: \(c)" }
        if let e = ContinueCheck.push("work", in: dir) { return "continue: push: \(e)" }
        guard git("switch", "-qc", "side"), git("commit", "-qm", "two", "--allow-empty"), git("switch", "-q", "work") else { return "continue: a second branch" }
        c = ContinueCheck.run(in: dir)
        guard c.blocked == nil, !c.toPush, c.stay == ["side"] else { return "continue: after the push: \(c)" }
        guard ContinueCheck.plain("https://me:token@host/a.git") == "https://host/a.git", ContinueCheck.plain("git@host:a.git") == "git@host:a.git" else { return "continue: a login in the address" }
        write("a", "2")
        return ContinueCheck.run(in: dir).blocked == "One file has changes that are not committed." ? nil : "continue: changes that are not committed"
    }

    /// Runs the main loop until it holds.
    @MainActor private static func until(_ seconds: Double, _ holds: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !holds() {
            if Date() > end { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return true
    }

    /// Runs the main loop until the work is done; nil after 40 seconds.
    @MainActor private static func wait<T>(_ work: @escaping @MainActor () async -> T) -> T? {
        var result: T?
        Task { result = await work() }
        _ = until(40) { result != nil }
        return result
    }

    /// The last line of JSON the app printed.
    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var all = Data()
        func add(_ d: Data) { lock.lock(); all += d; lock.unlock() }
        var json: [String: Any] {
            lock.lock(); defer { lock.unlock() }
            let last = all.split(separator: 10).last { $0.first == UInt8(ascii: "{") } ?? Data()
            return (try? JSONSerialization.jsonObject(with: last)) as? [String: Any] ?? [:]
        }
    }
}
