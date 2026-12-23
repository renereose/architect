import AppKit
import SwiftUI
import WebKit

extension Check {
    /// A debug build of the Windows app (`windows/src-tauri/target/debug/architect`), to check against the real one:
    /// `ARCHITECT_CHECK_PC=<it> ARCHITECT_LINK_LOCAL=1 swift run Architect --check` does only that.
    static let pcApp = ProcessInfo.processInfo.environment["ARCHITECT_CHECK_PC"]

    @MainActor static func remote(_ home: String) -> String? {
        let key = RemoteKey("ab12", "P/1"), copied = RemoteKey("cd34", "P/1")
        guard RemoteKey(text: key.text) == key, key.text == "pc:ab12/P/1", RemoteKey(text: "pc:ab12/")?.project == "", RemoteKey(text: "pc:/x") == nil,
              RemoteKey(text: UUID().uuidString) == nil, UUID(uuidString: key.text) == nil else { return "keys" }
        guard key.uuid == RemoteKey("ab12", "P/1").uuid, key.uuid != copied.uuid else { return "the browser's tabs of a project" }
        guard let p = RemoteProject(["id": "1", "name": "Demo", "open": 3, "work": "needsInput"]), p.work == .needsInput, p.open == 3, RemoteProject(["id": "1"]) == nil else { return "projects from the page" }
        guard RemotePage.quoted("a\"b\\\n</script>") == #""a\"b\\\n<\/script>""# else { return "quoting: \(RemotePage.quoted("a\"b\\\n</script>"))" }
        guard BrowserServer(name: "vite", port: 5173, here: 15173).label == "vite :5173, here :15173", BrowserServer(name: "vite", port: 5173, here: 5173).label == "vite :5173" else { return "server labels" }
        if let e = continuing(home) { return e }
        guard LinkHelper.program != nil else { print("  architect-link is not built, so nothing was connected"); return nil }

        let suite = "architect-check-" + UUID().uuidString
        Remote.defaults = UserDefaults(suiteName: suite)!
        Remote.store = { _ in .nonPersistent() }
        var active = true
        Remote.isActive = { active }
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let helper = Remote.shared.helper
        if let e: String = wait({ do { try await helper.start(); return try await LinkClient.ask(["op": "list"])["computers"] as? [Any] == nil ? "no list" : "" } catch { return "\(error)" } }), !e.isEmpty { return "helper: \(e)" }
        guard let pcApp else { return nil }

        // The PC: the Windows app on data of its own, its owner starting to pair.
        let pc = URL(fileURLWithPath: (realpath(home, nil).map { String(cString: $0) } ?? home) + "/pc"), demo = pc.appendingPathComponent("Demo"), said = Lines()
        try? FileManager.default.createDirectory(at: demo, withIntermediateDirectories: true)
        try? #"[{"id":"P","name":"Demo","path":"\#(demo.path)","tasks":[{"id":"T","title":"One","status":"inbox"}],"decisions":[]}]"#.write(to: pc.appendingPathComponent("projects.json"), atomically: true, encoding: .utf8)
        let drive = pc.appendingPathComponent("drive.js")
        try? #"(async () => { const i = window.__TAURI_INTERNALS__.invoke; await i("remote_pair"); i("drive_say", { text: JSON.stringify(await i("remote_state")) }); })()"#.write(to: drive, atomically: true, encoding: .utf8)
        func start(_ script: Bool) -> Process {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: pcApp)
            p.environment = ProcessInfo.processInfo.environment.merging(["ARCHITECT_HOME": pc.path, "ARCHITECT_LINK_LOCAL": "1"]) { $1 }
            if script { p.environment?["ARCHITECT_DRIVE"] = drive.path }
            p.standardOutput = out
            out.fileHandleForReading.readabilityHandler = { said.add($0.availableData) }
            try? p.run()
            return p
        }
        var app = start(true)
        defer { app.terminate() }
        guard until(20, { said.json["offer"] is [String: Any] }), let number = (said.json["offer"] as? [String: Any])?["number"] as? String else { return "the PC did not offer a number" }

        // Found on the network and paired by the six digits.
        let began = Date()
        let paired: String? = wait {
            do {
                let (first, stream) = try await LinkClient.open(["op": "look"])
                var found = first["found"] as? [[String: Any]] ?? []
                stream.waits(15)
                while found.isEmpty {
                    guard let next = await Task.detached(operation: { stream.line() }).value else { return "not found on the network" }
                    found = next["found"] as? [[String: Any]] ?? []
                }
                try await LinkClient.ask(["op": "pair", "id": found[0]["id"] as? String ?? "", "typed": number, "name": "Check Mac"])
                await Remote.shared.refresh()
                return ""
            } catch { return "\(error.localizedDescription)" }
        }
        guard paired == "" else { return "pairing: \(paired ?? "took too long")" }
        guard let c = Remote.shared.computers.first else { return "no computer after pairing: \(Remote.shared.problem ?? "")" }
        guard until(20, { c.projects.map(\.name) == ["Demo"] }) else { return "the page did not tell its projects (\(c.state))" }
        let time = Date().timeIntervalSince(began)

        // In a window nobody sees: a page without one, or a covered one, does not look for servers.
        let view = c.page.view, window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        if view.responds(to: Selector(("_setWindowOcclusionDetectionEnabled:"))) { view.setValue(false, forKey: "windowOcclusionDetectionEnabled") }
        window.contentView?.addSubview(view)
        window.orderFrontRegardless()
        defer { window.close() }

        // Its page, with nothing shown until it is selected.
        func js(_ s: String) -> Any? { wait { try? await c.page.view.callAsyncJavaScript(s, contentWorld: .page) } ?? nil }
        guard js("return document.querySelector('#header h2')?.textContent ?? ''") as? String == "" else { return "a project shows before one is selected" }
        Remote.selected = RemoteKey(c.id, "P")
        c.show()
        guard until(10, { js("return document.querySelector('#header h2')?.textContent ?? ''") as? String == "Demo" }) else { return "the selected project does not show" }
        c.run("terminal.new")
        guard until(10, { js("return document.querySelectorAll('.t-view').length") as? Int == 1 }) else { return "the menu's New Terminal" }
        var terminal = ""  // it is on the page before it runs
        guard until(10, { terminal = js("return (await window.__TAURI_INTERNALS__.invoke('list_terminals'))[0]?.id ?? ''") as? String ?? ""; return !terminal.isEmpty }) else { return "the terminal does not run" }
        _ = js("window.kept = 1; for (const data of 'python3 -m http.server 18765 --bind 127.0.0.1\\r') window.__TAURI_INTERNALS__.invoke('write_terminal', { id: '\(terminal)', data })")
        let speed = js("const t = performance.now(); for (let i = 0; i < 50; i++) await window.__TAURI_INTERNALS__.invoke('projects'); return (performance.now() - t) / 50") as? Double ?? -1
        if let shots = ProcessInfo.processInfo.environment["ARCHITECT_CHECK_SHOTS"] {
            _ = until(1.5) { false }
            shoot(c.page.view, shots + "/remote-terminal.png")
        }

        // Its server, in this Mac's browser. This Mac is also the PC here, so the port is taken and gets another number.
        c.run("tab.browser")
        guard until(20, { c.browser?.servers.first { $0.port == 18765 }?.here == 28765 }) else { return "the server of the PC: \(String(describing: c.browser))" }
        let there: String? = wait { await c.address(URL(string: "http://localhost:18765/x?y")!).absoluteString }
        guard there == "http://localhost:28765/x?y" else { return "an address of the PC led to \(there ?? "nothing")" }
        let answer: Int? = wait { ((try? await URLSession.shared.data(from: URL(string: "http://localhost:28765/")!))?.1 as? HTTPURLResponse)?.statusCode ?? 0 }
        guard answer == 200 else { return "its page: \(answer ?? 0)" }
        guard c.browserTabs == RemoteKey(c.id, "P").uuid else { return "the browser's tabs" }

        if let shots = ProcessInfo.processInfo.environment["ARCHITECT_CHECK_SHOTS"] { looks(c, shots) }

        // A project of this Mac goes on there: the page asks where, gets it with git, and offers to connect Claude Code.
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
        c.take(moved, remote: "git://127.0.0.1:19418/continue-origin.git", branch: "work")
        func press(_ title: String, _ button: String, before: String = "") -> Bool {
            until(15) { js("const d = [...document.querySelectorAll('dialog[open]')].find((d) => d.textContent.includes('\(title)')); if (!d) return false; \(before); const b = [...d.querySelectorAll('button')].find((b) => b.textContent === '\(button)'); if (!b || b.disabled) return false; b.click(); return true") as? Bool == true }
        }
        guard press("Where should Moved go?", "Choose this folder", before: "const i = d.querySelector('input'); if (i.value !== '\(code.path)') { i.value = '\(code.path)'; i.onchange(); return false }") else { return "continue: the page did not ask for a folder" }
        guard press("Connect Moved to Claude Code?", "Cancel") else { return "continue: did not get the project: \(js("return document.querySelector('dialog[open]')?.textContent ?? 'no dialog'") ?? "")" }
        guard until(5, { c.projects.map(\.name) == ["Demo", "Moved"] && Remote.shared.continued?.project == moved.id }), c.projects[1].open == 1,
              FileManager.default.fileExists(atPath: code.appendingPathComponent("Moved/a").path), Remote.selected == RemoteKey(c.id, c.projects[1].id) else { return "continue: \(c.projects), \(String(describing: Remote.selected))" }

        // The app there ends and starts again; meanwhile nobody is at this Mac. The page stays, and what was typed in it.
        active = false
        app.terminate()
        guard until(20, { c.state != .online }) else { return "a lost connection was not noticed" }
        app.waitUntilExit()
        app = start(false)
        guard until(60, { c.state == .online }) else { return "did not connect again" }
        guard until(10, { js("return window.kept") as? Int == 1 }), until(10, { (js("return (await window.__TAURI_INTERNALS__.invoke('projects')).length") as? Int) == 2 }) else { return "the page did not go on" }
        active = true
        c.run("tab.tasks")
        guard until(10, { js("return document.querySelector('[data-tab=Tasks]')?.hidden") as? Bool == false }) else { return "the board after reconnecting" }
        if let shots = ProcessInfo.processInfo.environment["ARCHITECT_CHECK_SHOTS"] { shoot(c.page.view, shots + "/remote-tasks.png") }

        _ = js("await window.__TAURI_INTERNALS__.invoke('stop_terminals')")
        let removed: Bool? = wait { await Remote.shared.remove(c); return Remote.shared.computers.isEmpty && Remote.selected == nil }
        guard removed == true else { return "removing it" }
        if let shots = ProcessInfo.processInfo.environment["ARCHITECT_CHECK_SHOTS"] { settings(shots + "/remote-settings-none.png") }
        print(String(format: "  paired and its projects listed in %.1fs, a call takes %.1f ms", time, speed))
        return nil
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

    /// Pictures of the Mac's side.
    @MainActor private static func looks(_ c: RemoteComputer, _ folder: String) {
        let model = BrowserModel(store: { _ in .nonPersistent() }), page = c.page.view, before = page.superview
        Remote.shared.browser = model
        let side = VStack(alignment: .leading) { RemoteSection(computer: c); Spacer() }.padding(8).frame(width: 250)
        picture(HStack(spacing: 0) { side; RemoteView(computer: c) }.background(Theme.window).environmentObject(model), NSSize(width: 1300, height: 760), "\(folder)/remote-browser.png")
        picture(PairView(), NSSize(width: 520, height: 420), "\(folder)/remote-pair.png")
        settings("\(folder)/remote-settings.png")
        before?.addSubview(page)
        page.frame = before?.bounds ?? page.frame
    }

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

    @MainActor private static func shoot(_ view: WKWebView, _ path: String) {
        let done: Bool? = wait {
            guard let image = try? await view.takeSnapshot(configuration: nil), let tiff = image.tiffRepresentation else { return false }
            return (try? NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
        }
        if done != true { print("  no picture at \(path)") }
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
