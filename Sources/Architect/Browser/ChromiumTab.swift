import Foundation

/// One page of a Chromium browser, driven over its own DevTools connection. It feeds a `BrowserPage`, which is what
/// the tab strip, toolbar and console read, so they work the same as with the built-in engine.
@MainActor
final class ChromiumTab {
    let project: UUID
    let browser: ChromiumBrowser
    private unowned let host: ChromiumHost
    weak var page: BrowserPage?
    private(set) var targetId: String?
    private var connection: DevToolsConnection?
    private var session: ChromiumSession?
    private var log = ChromiumLog()
    private var lastURL: URL?
    private var history: (index: Int, ids: [Int]) = (0, [])
    /// The browser closed this tab's window: the model drops the tab.
    var onGone: (ChromiumTab) -> Void = { _ in }

    init(project: UUID, browser: ChromiumBrowser, host: ChromiumHost) {
        self.project = project; self.browser = browser; self.host = host
    }

    // MARK: What the toolbar asks

    func go(_ url: URL) {
        lastURL = url
        page?.disconnected = nil
        page?.loading = true
        Task {
            do {
                if let c = connection, c.open {
                    let r = try await c.call("Page.navigate", ["url": url.absoluteString])
                    if let e = r["errorText"] as? String { page?.add("error", "Could not load \(url.absoluteString): \(e)"); page?.loading = false }
                } else {
                    try await open(url)
                }
            } catch { fail(error) }
        }
    }

    func back() { step(-1) }
    func forward() { step(1) }
    func reload() { command("Page.reload") }
    func stop() { command("Page.stopLoading"); page?.loading = false }
    func reopen() { if let u = lastURL { go(u) } }

    func bringToFront() {
        guard let id = targetId, let s = session else { return }
        Task { _ = try? await s.connection.call("Target.activateTarget", ["targetId": id]) }
        s.app?.activate()
    }

    /// Ends the tab and its window in the browser.
    func close() {
        connection?.close(); connection = nil
        if let id = targetId, let s = session {
            s.tabs[id] = nil
            Task { _ = try? await s.connection.call("Target.closeTarget", ["targetId": id]) }
        }
        targetId = nil; session = nil
    }

    // MARK: Connecting

    private func open(_ url: URL) async throws {
        let s = try await host.session(project, browser, address: url, owner: self)
        var id = s.takeFresh(for: self)
        if id == nil { id = try await s.connection.call("Target.createTarget", ["url": url.absoluteString])["targetId"] as? String }
        guard let id else { throw DevToolsConnection.Failure("\(browser.name) did not open a page.") }
        try await attach(id, in: s)
    }

    /// For a window the page itself opened.
    func adopt(_ id: String, in s: ChromiumSession) {
        page?.loading = true
        Task { do { try await attach(id, in: s) } catch { fail(error) } }
    }

    private func attach(_ id: String, in s: ChromiumSession) async throws {
        guard let socket = URL(string: "ws://127.0.0.1:\(s.port)/devtools/page/\(id)") else { return }
        let c = DevToolsConnection(socket)
        c.onEvent = { [weak self] m, p in self?.event(m, p) }
        session = s; targetId = id; connection = c
        s.tabs[id] = self
        for domain in ["Runtime", "Log", "Network", "Page"] { try await c.call(domain + ".enable") }
        await refresh()
        page?.loading = false
    }

    // MARK: From the browser

    private func event(_ method: String, _ p: [String: Any]) {
        switch method {
        case "Page.frameNavigated":
            guard let f = p["frame"] as? [String: Any], f["parentId"] == nil else { return }
            show(f["url"] as? String)
            Task { await refresh() }
        case "Page.navigatedWithinDocument": show(p["url"] as? String); Task { await refresh() }
        case "Page.frameStartedLoading": page?.loading = true; page?.progress = 0.5
        case "Page.frameStoppedLoading", "Page.loadEventFired": page?.loading = false
        default: for l in log.handle(method, p) { page?.add(l.kind, l.text) }
        }
    }

    /// Title and address from the browser's own target list, which also sees changes the page makes itself.
    func info(title: String?, url: String?) {
        if let title, page?.title != title { page?.title = title }
        show(url)
    }

    private func show(_ address: String?) {
        guard let address, let u = URL(string: address), u != page?.url else { return }
        lastURL = u
        page?.url = u
        page?.address = u.absoluteString
    }

    /// Whether back and forward lead anywhere.
    private func refresh() async {
        guard let r = try? await connection?.call("Page.getNavigationHistory"), let i = r["currentIndex"] as? Int,
              let entries = r["entries"] as? [[String: Any]] else { return }
        history = (i, entries.map { $0["id"] as? Int ?? 0 })
        page?.canGoBack = i > 0
        page?.canGoForward = i < entries.count - 1
        if i < entries.count, let t = entries[i]["title"] as? String, !t.isEmpty { page?.title = t }
    }

    private func step(_ d: Int) {
        let i = history.index + d
        guard history.ids.indices.contains(i) else { return }
        command("Page.navigateToHistoryEntry", ["entryId": history.ids[i]])
    }

    private func command(_ method: String, _ params: [String: Any] = [:]) {
        Task { do { try await connection?.call(method, params) } catch { fail(error) } }
    }

    /// The browser's window for this tab went away. If the whole browser went with it, the tab is only disconnected.
    func gone() {
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if session?.alive == true { onGone(self) } else { disconnected("\(browser.name) is not running.") }
        }
    }

    func disconnected(_ why: String) {
        connection?.close(); connection = nil
        if let id = targetId { session?.tabs[id] = nil }
        targetId = nil; session = nil
        page?.loading = false
        page?.disconnected = why
    }

    private func fail(_ error: Error) {
        page?.add("error", error.localizedDescription)
        page?.loading = false
        if targetId == nil { page?.disconnected = error.localizedDescription }
    }
}
