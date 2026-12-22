import AppKit
import Network
import Observation
import WebKit

/// The paired computers. Nothing runs and nothing connects before the owner paired one.
@MainActor @Observable
final class Remote {
    static let shared = Remote()
    private(set) var computers: [RemoteComputer] = []
    /// The sheet that pairs another one.
    var pairing = false
    /// A project of this Mac that is on another computer now, until the owner said what happens to it here.
    var continued: (project: UUID, computer: String)?
    /// Why the helper does not run.
    private(set) var problem: String?
    @ObservationIgnored let helper = LinkHelper()
    @ObservationIgnored weak var browser: BrowserModel?
    @ObservationIgnored private var network: NWPathMonitor?
    @ObservationIgnored private var started = false

    // The self-test replaces these three, to leave the owner's own settings and data alone.
    static var defaults = UserDefaults.standard
    static var store: @MainActor (UUID) -> WKWebsiteDataStore = { WKWebsiteDataStore(forIdentifier: $0) }
    /// Whether the owner is at this Mac.
    static var isActive: @MainActor () -> Bool = { NSApp.isActive }

    /// The selected project, when it is on another computer.
    static var selected: RemoteKey? {
        get { defaults.string(forKey: "selectedProject").flatMap(RemoteKey.init(text:)) }
        set { defaults.set(newValue?.text ?? "", forKey: "selectedProject") }
    }
    /// The computer whose project shows.
    var shown: RemoteComputer? { Self.selected.flatMap { key in computers.first { $0.id == key.computer } } }

    func start(browser: BrowserModel) {
        self.browser = browser
        guard !started else { return }  // a second window
        started = true
        // The helper keeps the pairings in this file; without one there is nothing to connect to.
        if FileManager.default.fileExists(atPath: supportDir.appendingPathComponent("link.json").path) { Task { await refresh() } }
    }

    /// Reads the paired computers from the helper, starting it if needed, and connects to each.
    func refresh() async {
        do {
            try await helper.start()
            let list = try await LinkClient.ask(["op": "list"], seconds: 10)["computers"] as? [[String: Any]] ?? []
            problem = nil
            let known = computers
            computers = list.compactMap { c in
                guard let id = c["id"] as? String else { return nil }
                let computer = known.first { $0.id == id } ?? RemoteComputer(id: id, name: c["name"] as? String ?? "PC")
                computer.route = (c["milliseconds"] as? Int).map { .init(direct: c["direct"] as? Bool == true, milliseconds: $0) }
                return computer
            }
            for gone in known where !computers.contains(where: { $0 === gone }) { gone.close() }
            if !computers.isEmpty { watch() }
            computers.forEach { $0.connect() }
        } catch {
            problem = error.localizedDescription
        }
        commands()
    }

    func remove(_ computer: RemoteComputer) async {
        do {
            try await LinkClient.ask(["op": "remove", "id": computer.id])
            if Self.selected?.computer == computer.id { Self.selected = nil }
            await refresh()
        } catch { Toast.shared.show(error.localizedDescription, icon: "exclamationmark.triangle") }
    }

    /// Connects again at once when the network changed or the Mac woke up, rather than after the next pause.
    private func watch() {
        guard network == nil else { return }
        helper.onEnd = { [weak self] in
            Task {
                try? await Task.sleep(for: .seconds(2))
                self?.computers.forEach { $0.forgetPorts() }
                await self?.refresh()
            }
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.networkChanged() }
        }
        monitor.start(queue: .main)
        network = monitor
        let center = NotificationCenter.default
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.networkChanged() }
        }
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.computers.forEach { $0.show() } }
        }
    }

    private func networkChanged() {
        Task {
            _ = try? await LinkClient.ask(["op": "network"], seconds: 10)
            computers.forEach { $0.connect() }
        }
    }

    /// The projects of the other computers in the command palette.
    func commands() {
        CommandRegistry.shared.replace(source: "remote", with: computers.flatMap { c in
            c.projects.map { p in
                Command(id: "project.go.\(RemoteKey(c.id, p.id).text)", title: { "Go to Project: \(p.name) on \(c.name)" }, run: { Self.selected = RemoteKey(c.id, p.id) })
            }
        })
    }

    /// A command of the menu bar goes to the page while it shows another computer's project. False: it is this Mac's.
    func takes(_ command: String) -> Bool {
        guard let shown else { return false }
        let own = ["file.goTo": "code.quickOpen", "file.save": "", "file.new": ""]  // the page saves with its own shortcut only
        guard command.hasPrefix("tab.") || command.hasPrefix("terminal.") || own[command] != nil else { return false }
        if command == "terminal.new", let tabs = shown.browserTabs { browser?.newTab(in: tabs); return true }
        if let id = own[command] ?? command as String?, !id.isEmpty { shown.run(id) }
        return true
    }

    /// Cmd+W: the browser's tab, else the page's pane; never the window. False when no other computer's project shows.
    func closeInnermost() -> Bool {
        guard let shown else { return false }
        if let tabs = shown.browserTabs { _ = browser?.closeActive(in: tabs) } else { shown.run("window.close") }
        return true
    }

    /// The unsaved files in the pages, as "main.py on PC".
    func unsaved() async -> [String] {
        var all: [String] = []
        for c in computers { all += await c.unsaved().map { "\($0) on \(c.name)" } }
        return all
    }
}
