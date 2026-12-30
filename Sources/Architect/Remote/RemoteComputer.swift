import AppKit
import Observation

/// A paired computer: the connection to it, and its projects and terminals, which the same views show as this Mac's own.
@MainActor @Observable
final class RemoteComputer: Identifiable {
    enum State: Equatable {
        case connecting, online, offline(String)
        /// Its Architect is from before this Mac could show its projects.
        case outdated
    }
    struct Route: Equatable { let direct: Bool, milliseconds: Int }

    let id: String
    let name: String
    private(set) var state = State.connecting
    var route: Route?
    /// It shares only some folders with this Mac (see `Far.limited`).
    private(set) var limited = false
    /// Asks for a folder there, for a new project or one that goes on there.
    var choosing: FolderChoice?

    @ObservationIgnored let far: Far
    @ObservationIgnored let store: Store
    @ObservationIgnored let terminals: Terminals
    @ObservationIgnored private var connecting: Task<Void, Never>?
    @ObservationIgnored private var tries = 0
    @ObservationIgnored private var closed = false
    /// The ports of the computer that are there on this Mac, and as which port. Each lasts as long as its stream.
    private(set) var ports: [Int: Int] = [:]
    @ObservationIgnored private var streams: [Int: LinkStream] = [:]
    @ObservationIgnored private var names: [String] = []

    init(id: String, name: String) {
        self.id = id
        self.name = name
        far = Far(id)
        store = Store(far: far)
        terminals = Terminals(far: far)
        terminals.store = store
        store.there?.failed = { Toast.shared.show($0, icon: "exclamationmark.triangle") }
        far.onEvent = { [weak self] event, payload in DispatchQueue.main.async { self?.heard(event, payload) } }
        far.onEnd = { [weak self] in DispatchQueue.main.async { self?.lost() } }
    }

    // MARK: connection

    /// Connects, unless it is or does: now, or after a pause that grows with the tries.
    func connect(now: Bool = true) {
        if state == .online || closed { return }
        if tries > 0 { connecting?.cancel(); connecting = nil }  // waiting for its next try
        guard connecting == nil else { return }
        connecting = Task { [weak self] in
            if !now, let tries = self?.tries { try? await Task.sleep(for: Self.pause(tries)) }
            while !Task.isCancelled, let self, !self.closed {
                do {
                    let stream = try await LinkClient.open(["op": "open", "id": self.id, "ask": ["op": "ui"]]).stream
                    if Task.isCancelled || self.closed { return stream.end() }
                    self.far.use(stream)
                    try await self.store.there?.sync(roll: true)
                    self.limited = self.far.limited
                    if self.limited { self.forgetPorts() }
                    await self.terminals.farBegin(self.far)
                    if Task.isCancelled || self.closed { return }
                    self.tries = 0
                    self.connecting = nil
                    self.state = .online
                    self.terminals.start()
                    self.listed()
                    self.show()
                    return await self.measure()
                } catch let e as FarError {
                    if Task.isCancelled { return }
                    self.far.end()
                    self.state = e.text.contains("not found") ? .outdated : .offline(e.text)
                } catch {
                    if Task.isCancelled { return }
                    self.state = .offline(error.localizedDescription)
                }
                self.tries += 1
                try? await Task.sleep(for: Self.pause(self.tries))
            }
        }
    }

    private static func pause(_ tries: Int) -> Duration { .seconds(tries == 0 ? 0 : min(30, 1 << min(tries, 5))) }

    private func lost() {
        terminals.farLost()
        guard state == .online else { return }  // it was still connecting, which goes on by itself
        state = .connecting
        route = nil
        tries = 1
        connect(now: false)
    }

    /// For its row in the sidebar. A moment after connecting: the direct way is found after the first one.
    private func measure() async {
        for pause in [2, 8] {
            try? await Task.sleep(for: .seconds(pause))
            guard state == .online, let all = try? await LinkClient.ask(["op": "list"], seconds: 5)["computers"] as? [[String: Any]],
                  let me = all.first(where: { $0["id"] as? String == id }), let ms = me["milliseconds"] as? Int else { continue }
            route = Route(direct: me["direct"] as? Bool == true, milliseconds: ms)
        }
    }

    /// It was removed.
    func close() {
        closed = true
        connecting?.cancel()
        far.end()
        forgetPorts()
        for p in store.projects { Remote.shared.browser?.closeAll(in: p.id) }
    }

    // MARK: what it tells

    private func heard(_ event: String, _ payload: Any) {
        switch event {
        case "changed":
            Task { try? await store.there?.sync(); listed() }
        case "terminals", "terminal-ended": Task { await terminals.refresh() }
        case "work-status":
            guard let (event, project) = terminals.farHeard(payload as? [String: Any] ?? [:]), let p = store.projects.first(where: { $0.id == project }) else { return }
            store.notify(event, for: p, in: terminals, on: name)
        default: break
        }
    }

    /// The names of its projects may have changed, which the palette lists.
    private func listed() {
        let now = store.projects.map { $0.id.uuidString + $0.name }
        if now != names { names = now; Remote.shared.commands() }
    }

    /// Its project shows, or the owner is back at this Mac.
    func show() {
        guard state == .online else { return }
        if Remote.shared.shown !== self { forgetPorts() } else if Remote.isActive() { terminals.farBack() }
    }

    /// The key a project has in `selectedProject`.
    func key(_ project: UUID) -> RemoteKey? { far.project(project).map { RemoteKey(id, $0) } }

    // MARK: projects

    /// Makes a folder there a project, and shows it. Throws what the computer says.
    func add(_ folder: String) async throws {
        let project = try await far.ask("add_project", ["path": folder]) as? String ?? ""
        try await opened(project)
    }

    /// Hands a project of this Mac over: it gets the code with git, into a new folder in `parent`. Without `board`, the
    /// board that is there already stays.
    func take(_ project: Project, remote: String, branch: String, parent: String, board: Bool) async throws {
        var ask: [String: Any] = ["parent": parent, "name": project.name, "remote": remote, "branch": branch]
        if board { ask["board"] = FarProjects.there(project, id: project.id.uuidString) }
        try await opened(far.ask("continue_project", ask) as? String ?? "")
        Remote.shared.continued = (project.id, name)
    }

    private func opened(_ project: String) async throws {
        try await store.there?.sync()
        listed()
        Remote.selected = RemoteKey(id, project)
        if let p = store.projects.first(where: { far.project($0.id) == project }) { store.installHooks(in: p.activePath, claude: p.claude) }
    }

    // MARK: ports

    /// Makes a port of the computer reachable on this Mac: as the same port, or 10000 beside it when this Mac uses that
    /// one itself. Returns the port here.
    @discardableResult
    func bring(_ port: Int) async throws -> Int {
        if let known = ports[port] { return known }
        let other = port > 40000 ? port - 10000 : port + 10000
        for here in port < 1024 ? [other] : [port, other] {
            do {
                let stream = try await LinkClient.open(["op": "forward", "id": id, "port": port, "at": here]).stream
                if let known = ports[port] { return known }  // asked for twice at once
                (ports[port], streams[port]) = (here, stream)
                return here
            } catch let e as LinkError where e.taken {
                if let known = ports[port] { return known }
            }
        }
        throw LinkError(text: "This Mac uses the ports \(port) and \(other) itself.")
    }

    /// So this Mac's own servers can have them again.
    func forgetPorts() { (ports, streams) = ([:], [:]) }

    /// An address typed or clicked in the browser: one of the computer itself leads through the connection.
    func address(_ url: URL) async -> URL {
        guard let host = url.host()?.lowercased(), host == "localhost" || host == "0.0.0.0" || host == "[::1]" || host == "::1" || host.hasPrefix("127."),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let port = parts.port ?? (parts.scheme == "https" ? 443 : 80)
        guard !ports.values.contains(port) || ports[port] != nil, let here = try? await bring(port) else { return url }
        parts.port = here
        if host == "0.0.0.0" { parts.host = "localhost" }
        return parts.url ?? url
    }

    /// Opens an address from a terminal or a server's card in this Mac's browser tab of the project that shows.
    func browse(_ url: URL) {
        guard let project = Remote.project, store.projects.contains(where: { $0.id == project }), let model = Remote.shared.browser else { return }
        let tabs = model.tabs(of: project)
        (tabs.active.url == nil ? tabs.active : model.newTab(in: project, home: false)).go(url.absoluteString)
        UserDefaults.standard.set(ProjectTab.browser.rawValue, forKey: "tab")
    }
}
