import AppKit
import Observation
import WebKit

/// A paired computer: its connection, and the page that is Architect's interface there. The page stays loaded also
/// while it is not shown, because it tells the sidebar what goes on; while the connection is lost it keeps what was typed.
@MainActor @Observable
final class RemoteComputer: Identifiable {
    enum State: Equatable { case connecting, online, offline(String) }
    struct Route: Equatable { let direct: Bool, milliseconds: Int }
    /// Where this Mac's own browser goes over the page, and the servers its project has running.
    struct Browser: Equatable { let project: String, top: Double, servers: [BrowserServer] }

    let id: String
    let name: String
    private(set) var state = State.connecting
    private(set) var projects: [RemoteProject] = []
    private(set) var browser: Browser?
    var route: Route?

    @ObservationIgnored private(set) lazy var page = RemotePage(self)
    @ObservationIgnored private var connecting: Task<Void, Never>?
    @ObservationIgnored private var tries = 0
    @ObservationIgnored private var closed = false
    /// The project the page shows, as far as this side told it.
    @ObservationIgnored private var at: String?
    /// The tab to show a project on, once: after a click on a notice.
    @ObservationIgnored var tab: String?
    /// The ports of the computer that are there on this Mac, and as which port. Each lasts as long as its stream.
    @ObservationIgnored private var ports: [Int: (here: Int, stream: LinkStream)] = [:]

    init(id: String, name: String) { self.id = id; self.name = name }

    // MARK: connection

    /// Connects now, unless it is or does.
    func connect() {
        if state == .online || closed { return }
        if tries > 0 { connecting?.cancel(); connecting = nil }  // waiting for its next try
        guard connecting == nil else { return }
        connecting = Task { [weak self] in
            while !Task.isCancelled, let self, !self.closed {
                do {
                    let stream = try await LinkClient.open(["op": "open", "id": self.id, "ask": ["op": "ui"]]).stream
                    if Task.isCancelled || self.closed { return stream.end() }
                    self.tries = 0
                    self.connecting = nil
                    self.state = .online
                    self.at = nil
                    self.page.use(stream)
                    self.show()
                    return await self.measure()
                } catch {
                    if Task.isCancelled { return }
                    self.state = .offline(error.localizedDescription)
                }
                self.tries += 1
                // The page of a computer that is off costs next to nothing to ask for again.
                try? await Task.sleep(for: .seconds(min(30, 1 << min(self.tries, 5))))
            }
        }
    }

    func lost() {
        guard state == .online else { return }
        state = .connecting
        route = nil
        browser = nil
        connect()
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
        forgetPorts()
        for p in projects { Remote.shared.browser?.closeAll(in: RemoteKey(id, p.id).uuid) }
        page.close()
    }

    // MARK: what shows

    /// Brings the page to the selected project. Showing one takes its terminals from the computer's own window, so
    /// after a lost connection that waits until the owner is at this Mac.
    func show() {
        guard state == .online else { return }
        let project = Remote.selected.flatMap { $0.computer == id ? $0.project : nil } ?? ""
        if project.isEmpty {
            forgetPorts()
            if at != "" { page.call("hide()") }
            at = ""
        } else if (at != project || tab != nil), Remote.isActive() {
            page.call("select(\(RemotePage.quoted(project))\(tab.map { ", " + RemotePage.quoted($0) } ?? ""))")
            (at, tab) = (project, nil)
        }
    }

    func addProject() {
        Remote.selected = RemoteKey(id)
        page.call("addProject()")
    }

    func run(_ command: String) { page.call("run(\(RemotePage.quoted(command)))") }

    func unsaved() async -> [String] { await page.value("unsaved()") as? [String] ?? [] }

    /// The browser tabs that show, if they do.
    var browserTabs: UUID? { browser.map { RemoteKey(id, $0.project).uuid } }

    // MARK: what the page says

    func heard(_ said: [String: Any]) {
        if let list = said["projects"] as? [[String: Any]] {
            let new = list.compactMap(RemoteProject.init)
            for gone in projects where !new.contains(where: { $0.id == gone.id }) { Remote.shared.browser?.closeAll(in: RemoteKey(id, gone.id).uuid) }
            let named = projects.map(\.name) != new.map(\.name)
            projects = new
            if named { Remote.shared.commands() }
        }
        if let project = said["selected"] as? String, Remote.selected?.computer == id {
            at = project
            Remote.selected = RemoteKey(id, project)
        }
        if let b = said["browser"] { place(b as? [String: Any]) }
        if let text = said["go"] as? String, let key = Remote.selected, key.computer == id, let model = Remote.shared.browser {
            let tabs = model.tabs(of: key.uuid)
            (tabs.active.url == nil ? tabs.active : model.newTab(in: key.uuid, home: false)).go(text)
        }
        if let text = said["open"] as? String, let url = URL(string: text), ["http", "https", "mailto"].contains(url.scheme?.lowercased()) { NSWorkspace.shared.open(url) }
        if let text = said["copy"] as? String {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        if let n = said["notify"] as? [String: Any], let project = n["project"] as? String {
            Notices.shared.post(n["body"] as? String ?? "", title: "\(n["title"] as? String ?? "Architect") on \(name)", project: RemoteKey(id, project).text, sound: n["sound"] as? Bool ?? true)
        }
        if said["reload"] != nil { page.reload() }
    }

    private func place(_ b: [String: Any]?) {
        guard let b, let project = b["project"] as? String, let top = b["top"] as? Double else { return browser = nil }
        let servers = (b["servers"] as? [[String: Any]] ?? []).compactMap { s in
            (s["port"] as? Int).map { BrowserServer(name: s["name"] as? String ?? "Server", port: $0, here: ports[$0]?.here) }
        }
        browser = Browser(project: project, top: top, servers: servers)
        // All of them: a page of one often asks another one for its data, by its port.
        for s in servers where s.here == nil { Task { _ = try? await bring(s.port) } }
    }

    // MARK: ports

    /// Makes a port of the computer reachable on this Mac: as the same port, or 10000 beside it when this Mac uses that
    /// one itself. Returns the port here.
    func bring(_ port: Int) async throws -> Int {
        if let known = ports[port] { return known.here }
        let other = port > 40000 ? port - 10000 : port + 10000
        for here in port < 1024 ? [other] : [port, other] {
            do {
                let stream = try await LinkClient.open(["op": "forward", "id": id, "port": port, "at": here]).stream
                if let known = ports[port] { return known.here }  // asked for twice at once
                ports[port] = (here, stream)
                if let b = browser {
                    browser = Browser(project: b.project, top: b.top, servers: b.servers.map { $0.port == port ? BrowserServer(name: $0.name, port: port, here: here) : $0 })
                }
                return here
            } catch let e as LinkError where e.taken {
                if let known = ports[port] { return known.here }
            }
        }
        throw LinkError(text: "This Mac uses the ports \(port) and \(other) itself.")
    }

    /// So this Mac's own servers can have them again.
    func forgetPorts() { ports = [:] }

    /// An address typed or clicked in the browser: one of the computer itself leads through the connection.
    func address(_ url: URL) async -> URL {
        guard let host = url.host()?.lowercased(), host == "localhost" || host == "0.0.0.0" || host == "[::1]" || host == "::1" || host.hasPrefix("127."),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let port = parts.port ?? (parts.scheme == "https" ? 443 : 80)
        guard !ports.values.contains(where: { $0.here == port }) || ports[port] != nil, let here = try? await bring(port) else { return url }
        parts.port = here
        if host == "0.0.0.0" { parts.host = "localhost" }
        return parts.url ?? url
    }
}
