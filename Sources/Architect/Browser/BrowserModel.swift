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

    /// Tabs of a project share its cookies and storage. The check passes a store that leaves nothing on disk.
    init(store: @escaping @MainActor (UUID) -> WKWebsiteDataStore = { WKWebsiteDataStore(forIdentifier: $0) }) { self.store = store }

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
    func newTab(in project: UUID) -> BrowserPage {
        var t = tabs(of: project)
        let p = newPage(project)
        t.pages.append(p)
        t.active = p
        update(project, t)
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
        objectWillChange.send()
    }

    /// Shows a running server: in the tab that is already on its port, else in the active tab if blank, else in a new one.
    func show(port: Int, in project: UUID) {
        let t = tabs(of: project)
        if let p = t.pages.first(where: { BrowserScan.port(of: $0.url) == port }) { return activate(p, in: project) }
        (t.active.url == nil ? t.active : newTab(in: project)).go(String(port))
    }

    private func newPage(_ project: UUID) -> BrowserPage {
        let p = BrowserPage(store(project))
        p.openTab = { [weak self] in _ = self?.newTab(in: project).view?.load($0) }
        return p
    }

    private func update(_ project: UUID, _ t: Tabs) {
        objectWillChange.send()
        autoLoaded.insert(project)  // the owner is using the tabs: do not fill a blank one for them
        tabs[project] = t
    }
}
