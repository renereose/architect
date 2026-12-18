import AppKit

/// A running Chromium browser on one project's profile, and the connection to it.
@MainActor
final class ChromiumSession {
    let project: UUID
    let browser: ChromiumBrowser
    let port: Int
    let pid: Int32
    let connection: DevToolsConnection
    /// Tabs by target id, to route title and address changes and closings seen on the browser connection.
    var tabs: [String: ChromiumTab] = [:]
    /// The page a fresh start opened with the address it was started with, for the tab that asked for the start.
    fileprivate var fresh: (target: String, owner: ObjectIdentifier)?

    init(project: UUID, browser: ChromiumBrowser, port: Int, pid: Int32, connection: DevToolsConnection) {
        self.project = project; self.browser = browser; self.port = port; self.pid = pid; self.connection = connection
    }

    var alive: Bool { connection.open }

    /// The running browser app, if the pid still is one (a pid file can outlive a crash).
    var app: NSRunningApplication? {
        NSRunningApplication(processIdentifier: pid).flatMap { $0.bundleIdentifier == browser.bundleID ? $0 : nil }
    }

    func takeFresh(for tab: ChromiumTab) -> String? {
        guard let f = fresh, f.owner == ObjectIdentifier(tab) else { return nil }
        fresh = nil
        return f.target
    }
}

/// Starts and stops the Chromium browsers Architect uses, one per project. A browser is only ever closed here if it
/// runs on a profile folder of Architect's own (`browser-profiles/<project id>`), which includes one started before an
/// app restart; the owner's own browser and profile are never touched.
@MainActor
final class ChromiumHost {
    private let data: URL
    private var sessions: [UUID: ChromiumSession] = [:]
    private var starting: [UUID: Task<ChromiumSession, Error>] = [:]
    /// A page opened a window: the project, its new target, and the target that opened it.
    var onPopup: (UUID, String, String) -> Void = { _, _, _ in }

    init(data: URL = supportDir) { self.data = data }

    func session(of project: UUID) -> ChromiumSession? { sessions[project] }

    /// The project's browser, started if needed with `address` as its first page, else reconnected to.
    func session(_ project: UUID, _ browser: ChromiumBrowser, address: URL, owner: ChromiumTab) async throws -> ChromiumSession {
        if let s = sessions[project], s.alive { return s }
        if let t = starting[project] { return try await t.value }
        let t = Task { try await start(project, browser, address, owner: ObjectIdentifier(owner)) }
        starting[project] = t
        defer { starting[project] = nil }
        return try await t.value
    }

    private func start(_ project: UUID, _ browser: ChromiumBrowser, _ address: URL, owner: ObjectIdentifier) async throws -> ChromiumSession {
        let profile = ChromiumEngine.profileDir(project: project, in: data)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        let activePort = profile.appendingPathComponent("DevToolsActivePort"), pidFile = profile.appendingPathComponent("architect.pid")
        func read() -> (port: Int, path: String)? { ChromiumEngine.parseActivePort(try? String(contentsOf: activePort, encoding: .utf8)) }

        // Still running from before an app restart: connect to it instead of starting a second one on the same profile.
        if let ap = read(), let socket = await DevToolsHTTP.browserSocket(port: ap.port) {
            let pid = (try? String(contentsOf: pidFile, encoding: .utf8)).flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            return try await connect(project, browser, ap.port, pid, socket, fresh: nil)
        }
        try? FileManager.default.removeItem(at: activePort)  // left by a browser that is gone

        guard let exe = browser.executable else { throw DevToolsConnection.Failure("Could not find the program inside \(browser.name).") }
        let process = Process()
        process.executableURL = exe
        process.arguments = ChromiumEngine.arguments(profile: profile, address: address.absoluteString)
        process.standardInput = FileHandle.nullDevice; process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run()
        try? String(process.processIdentifier).write(to: pidFile, atomically: true, encoding: .utf8)

        // The browser writes its port when it is ready; half a minute is far more than it needs.
        for _ in 0..<300 {
            if let ap = read(), let socket = await DevToolsHTTP.browserSocket(port: ap.port) {
                return try await connect(project, browser, ap.port, process.processIdentifier, socket, fresh: owner)
            }
            if !process.isRunning {
                throw DevToolsConnection.Failure("\(browser.name) quit right after it started. If it is open on another profile only, quit it and try again.")
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw DevToolsConnection.Failure("\(browser.name) did not report its debugging port within 30 seconds, so Architect cannot show its pages.")
    }

    private func connect(_ project: UUID, _ browser: ChromiumBrowser, _ port: Int, _ pid: Int32, _ socket: URL, fresh: ObjectIdentifier?) async throws -> ChromiumSession {
        let c = DevToolsConnection(socket)
        let s = ChromiumSession(project: project, browser: browser, port: port, pid: pid, connection: c)
        c.onEvent = { [weak self, weak s] method, p in
            guard let self, let s else { return }
            let info = p["targetInfo"] as? [String: Any]
            let id = (info?["targetId"] as? String) ?? (p["targetId"] as? String) ?? ""
            switch method {
            case "Target.targetInfoChanged": s.tabs[id]?.info(title: info?["title"] as? String, url: info?["url"] as? String)
            case "Target.targetDestroyed": s.tabs[id]?.gone()
            case "Target.targetCreated":
                if info?["type"] as? String == "page", s.tabs[id] == nil, let opener = info?["openerId"] as? String, s.tabs[opener] != nil {
                    self.onPopup(project, id, opener)
                }
            default: break
            }
        }
        c.onClose = { [weak self, weak s] in
            guard let self, let s else { return }
            if self.sessions[project] === s { self.sessions[project] = nil }
            for t in Array(s.tabs.values) { t.disconnected("\(browser.name) is not running.") }
        }
        do { try await c.call("Target.setDiscoverTargets", ["discover": true]) } catch { c.close(); throw error }
        if let owner = fresh, let first = await DevToolsHTTP.pages(port: port).first { s.fresh = (first.id, owner) }
        sessions[project] = s
        return s
    }

    /// Closes the project's browser, if Architect has one open for it.
    func stop(_ project: UUID) {
        guard let s = sessions.removeValue(forKey: project) else { return }
        Task { _ = try? await s.connection.call("Browser.close"); s.connection.close() }
    }

    /// For quitting: ends every browser Architect has open, without waiting for an answer.
    func stopAll() {
        for s in sessions.values { s.app?.terminate() }
        sessions = [:]
    }
}
