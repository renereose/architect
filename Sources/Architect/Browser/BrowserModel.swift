import Foundation
import WebKit

/// Each project's browser tabs, kept so the pages survive switching tabs and projects. Closing a tab frees its page.
@MainActor
final class BrowserModel: ObservableObject {
    struct Tabs {
        var pages: [BrowserPage]  // never empty
        var active: BrowserPage
    }

    // Not @Published: a view that asks for a project's first page creates it, and views may not publish while drawing.
    private var tabs: [UUID: Tabs] = [:]
    /// Projects whose running server is not to be loaded by itself (any more).
    var autoLoaded: Set<UUID> = []
    private let store: @MainActor (UUID) -> WKWebsiteDataStore
    /// Starts and stops the Chromium browsers of projects that use one.
    let chromium: ChromiumHost
    /// Project folders, so a project's own browser setting applies. Filled in by the Browser tab.
    var paths: [UUID: String] = [:]
    /// For the projects of other computers, see `BrowserPage.resolve`.
    var resolve: [UUID: (URL) async -> URL] = [:]

    /// Tabs of a project share its cookies and storage. The check passes a store that leaves nothing on disk.
    init(store: @escaping @MainActor (UUID) -> WKWebsiteDataStore = { WKWebsiteDataStore(forIdentifier: $0) }, chromium: ChromiumHost? = nil) {
        self.store = store
        let chromium = chromium ?? ChromiumHost()
        self.chromium = chromium
        chromium.onPopup = { [weak self] project, target, opener in self?.adopt(target, openedBy: opener, in: project) }
    }

    func tabs(of project: UUID) -> Tabs {
        if let t = tabs[project] { return t }
        let p = newPage(project)
        let t = Tabs(pages: [p], active: p)
        tabs[project] = t
        return t
    }

    /// The page of the active tab.
    func page(for project: UUID) -> BrowserPage { tabs(of: project).active }

    @discardableResult
    func newTab(in project: UUID, home: Bool = true) -> BrowserPage {
        var t = tabs(of: project)
        let p = newPage(project)
        t.pages.append(p)
        t.active = p
        update(project, t)
        // The owner's home page, unless the tab is opened for an address of its own.
        let page = Preferences.shared[.browserHomePage, project: paths[project]]
        if home, !page.isEmpty { p.go(page) }
        return p
    }

    func activate(_ page: BrowserPage, in project: UUID) {
        var t = tabs(of: project)
        t.active = page
        update(project, t)
    }

    /// Closes a tab and frees its browser. The neighbour takes over; after the last one a blank tab is left.
    func close(_ page: BrowserPage, in project: UUID) {
        guard var t = tabs[project], let i = t.pages.firstIndex(where: { $0 === page }) else { return }
        page.close()
        t.pages.remove(at: i)
        // The browser Architect started goes with the project's last browser tab.
        if page.chromium != nil, !t.pages.contains(where: { $0.chromium?.targetId != nil }) { chromium.stop(project) }
        if t.pages.isEmpty { t.pages = [newPage(project)] }
        if t.active === page { t.active = t.pages[min(i, t.pages.count - 1)] }
        update(project, t)
    }

    /// False if there is nothing to close: a single blank tab.
    func closeActive(in project: UUID) -> Bool {
        let t = tabs(of: project)
        if t.pages.count == 1, t.active.url == nil { return false }
        close(t.active, in: project)
        return true
    }

    /// For a project that is removed.
    func closeAll(in project: UUID) {
        tabs.removeValue(forKey: project)?.pages.forEach { $0.close() }
        chromium.stop(project)
        objectWillChange.send()
    }

    /// Shows a running server: in the tab that is already on its port, else in the active tab if blank, else in a new one.
    func show(port: Int, in project: UUID) {
        let t = tabs(of: project)
        if let p = t.pages.first(where: { BrowserScan.port(of: $0.url) == port }) { return activate(p, in: project) }
        (t.active.url == nil ? t.active : newTab(in: project)).go(String(port))
    }

    /// Ends every browser Architect started. For "Quit and Stop All Terminals".
    func stopAll() { chromium.stopAll() }

    /// A window a Chromium page opened (a sign-in popup, a link with a target) becomes a tab here too.
    private func adopt(_ target: String, openedBy opener: String, in project: UUID) {
        guard let s = chromium.session(of: project), s.tabs[target] == nil, let from = s.tabs[opener] else { return }
        let p = chromiumPage(project, from.browser)
        var t = tabs(of: project)
        t.pages.append(p)
        t.active = p
        update(project, t)
        p.chromium?.adopt(target, in: s)
    }

    private func chromiumPage(_ project: UUID, _ browser: ChromiumBrowser) -> BrowserPage {
        let tab = ChromiumTab(project: project, browser: browser, host: chromium)
        let p = BrowserPage(chromium: tab)
        p.resolve = resolve[project]
        tab.onGone = { [weak self, weak p] _ in if let self, let p { self.close(p, in: project) } }
        return p
    }

    private func newPage(_ project: UUID) -> BrowserPage {
        let engine = Preferences.shared[.browserEngine, project: paths[project]]
        if let b = ChromiumEngine.browser(bundleID: engine) { return chromiumPage(project, b) }
        let p = BrowserPage(store(project))
        p.resolve = resolve[project]
        p.openTab = { [weak self] in _ = self?.newTab(in: project, home: false).view?.load($0) }
        return p
    }

    private func update(_ project: UUID, _ t: Tabs) {
        objectWillChange.send()
        autoLoaded.insert(project)  // the owner is using the tabs: do not fill a blank one for them
        tabs[project] = t
    }
}
