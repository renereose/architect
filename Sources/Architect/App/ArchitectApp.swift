import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var code: CodeModel?
    weak var browser: BrowserModel?
    /// Set by "Quit and Stop All Terminals"; cleared when that quit is cancelled, so a later plain quit keeps them.
    var stopTerminals = false

    /// Quitting with unsaved files asks first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let code, !code.dirty.isEmpty else { return remoteAllowsQuit(sender) }
        let names = code.dirty.map { ($0 as NSString).lastPathComponent }.sorted()
        let alert = NSAlert()
        alert.messageText = names.count == 1 ? "Save your changes to \(names[0])?" : "Save your changes to \(names.count) files?"
        alert.informativeText = (names.count == 1 ? "" : names.joined(separator: ", ") + ". ") + "They are lost if you quit without saving."
        alert.addButton(withTitle: names.count == 1 ? "Save" : "Save All")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit Without Saving").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertThirdButtonReturn: return remoteAllowsQuit(sender)
        case .alertFirstButtonReturn:
            // Quits again once everything is written; a file that could not be saved keeps the app open.
            Task { if await code.saveAll() { sender.terminate(nil) } else { stopTerminals = false; code.reportUnsaved() } }
            return .terminateCancel
        default:
            stopTerminals = false
            return .terminateCancel
        }
    }

    /// The files open on other computers are in their pages, which have to be asked.
    private func remoteAllowsQuit(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Remote.shared.computers.contains(where: { $0.state == .online }) else { return .terminateNow }
        Task {
            let files = await Remote.shared.unsaved()
            var quit = files.isEmpty
            if !quit {
                let alert = NSAlert()
                alert.messageText = "Quit without saving?"
                alert.informativeText = "Your changes to \(files.joined(separator: ", ")) are lost."
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Quit Without Saving").hasDestructiveAction = true
                quit = alert.runModal() == .alertSecondButtonReturn
            }
            if !quit { stopTerminals = false }
            sender.reply(toApplicationShouldTerminate: quit)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Also the Chromium browsers the app started. A plain quit ends the terminals too when the owner chose that.
        if stopTerminals || !Preferences.shared[.generalQuitKeepsTerminals] { DaemonClient.quit(); browser?.stopAll() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed so the window comes to the front when launched with `swift run`.
        NSApp.setActivationPolicy(.regular)
        Preferences.shared.applyAppearance()
        ShortcutOverrides.start()
        _ = Notices.shared  // listening before the click on a notice that started the app arrives
        // A test instance stays behind, so it does not catch what the owner is typing elsewhere.
        if ProcessInfo.processInfo.environment["ARCHITECT_HOME"] == nil { NSApp.activate(ignoringOtherApps: true) }
    }
}

struct ArchitectApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = Store()
    @StateObject private var terminals = Terminals()
    @StateObject private var code = CodeModel()
    @StateObject private var disk = DiskModel()
    @StateObject private var runs = RunsModel()
    @StateObject private var browser = BrowserModel()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    /// Follows `CommandRegistry.revision`, so the menus are built again when commands or shortcuts change.
    @State private var menuVersion = 0
    @AppStorage("tab") private var tab: ProjectTab = .tasks
    @AppStorage("sidebar") private var sidebar = true
    @AppStorage("selectedProject") private var selectedProject = ""
    private var project: Project? { store.projects.first { $0.id.uuidString == selectedProject } }

    init() {
        ShortcutOverrides.follow()  // before the menu bar is first built, so it has the saved shortcuts
    }

    var body: some Scene {
        WindowGroup("Architect", id: "main") {
            ContentView()
                .environmentObject(store)
                .environmentObject(terminals)
                .environmentObject(code)
                .environmentObject(disk)
                .environmentObject(runs)
                .environmentObject(browser)
                .frame(minWidth: 960, minHeight: 600)
                .onAppear { appDelegate.code = code; appDelegate.browser = browser; registerCommands() }
                .onChange(of: projectSignature) { registerProjectCommands() }
                .onChange(of: registry.revision) { _, v in menuVersion = v }
                .onChange(of: themeSignature) { registerThemeCommands() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            // Menu commands, so the shortcuts work while a terminal or a web view has focus. None is ever disabled:
            // SwiftUI does not refresh that in time, and a key press on a stale disabled item is lost.
            // Every item is a registered command (see Commands.swift); the palette lists the same ones.
            CommandGroup(replacing: .newItem) {
                item("file.new"); item("window.new")
                Divider()
                item("terminal.new"); item("terminal.splitRight"); item("terminal.splitDown")
                item("file.goTo"); item("palette.open")
            }
            CommandGroup(replacing: .saveItem) { item("window.close"); item("file.save") }
            CommandGroup(replacing: .help) { item("app.welcome"); item("app.whatsNew") }
            CommandGroup(after: .appTermination) { item("app.quitAll") }
            CommandGroup(before: .sidebar) {
                item("view.toggleSidebar")
                TabNamesPicker()
                Divider()
                ForEach(ProjectTab.allCases) { item("tab.\($0)") }
                Divider()
            }
        }
        Settings {
            SettingsView().environmentObject(store)
        }
        .windowResizability(.contentMinSize)
    }

    private var registry: CommandRegistry { .shared }
    private var projectSignature: String { store.projects.map { $0.id.uuidString + $0.name }.joined() }
    private var themeSignature: String { Preferences.shared.custom.map { $0.id + $0.name }.joined() }

    /// A menu item for a registered command, with its shortcut (default or overridden).
    /// A menu item for a registered command, with its shortcut (default or overridden).
    @ViewBuilder private func item(_ id: String) -> some View {
        // Read here so the menu bar is built again when they change, as when the titles were written out in this place.
        let _ = (menuVersion, tab, sidebar)
        if let c = registry.command(id) {
            let keys = registry.shortcut(for: c)
            // Looked up again when pressed: the command registered at launch has no action yet (see CommandRegistry.shared).
            // A new identity when the shortcut changes: SwiftUI does not apply a changed shortcut to an existing item.
            Button(c.title()) { if !Remote.shared.takes(id) { registry.command(id).map(registry.run) } }
                .keyboardShortcut(keys?.keyboardShortcut).id(id + " " + (keys?.text ?? ""))
        }
    }

    private func registerCommands() {
        func add(_ id: String, _ title: @escaping @autoclosure () -> String, _ group: String? = nil,
                 enabled: @escaping () -> Bool = { true }, run: @escaping () -> Void) {
            let shortcut = CommandRegistry.defaultKeys(id).flatMap { Shortcut($0) }
            registry.register(Command(id: id, title: title, group: group, shortcut: shortcut, enabled: enabled, run: run))
        }
        let hasProject = { project != nil }
        add("file.new", "New File", enabled: hasProject) {
            if let project { code.newUntitled(in: project.activePath); tab = .code }
        }
        add("window.new", "New Window") { openWindow(id: "main") }
        add("terminal.new", tab == .browser ? "New Browser Tab" : "New Terminal", enabled: hasProject) {
            if tab == .browser, let project { browser.newTab(in: project.id) } else { newTerminal(.here) }
        }
        add("terminal.splitRight", "Split Terminal Right", enabled: hasProject) { newTerminal(.right) }
        add("terminal.splitDown", "Split Terminal Down", enabled: hasProject) { newTerminal(.below) }
        add("file.goTo", "Go to File…", enabled: hasProject) { if project != nil { tab = .code; code.quickOpen = true } }
        add("palette.open", "Command Palette…") { registry.paletteOpen = true }
        add("window.close", "Close") { close() }
        add("file.save", "Save", enabled: { openFile != nil }) {
            if let file = openFile, code.dirty.contains(file) || code.untitled.contains(file) { Task { if await code.save(file) { Toast.shared.show("Saved") } } }
        }
        add("remote.pair", "Pair Another Computer…") { Remote.shared.pairing = true }
        add("app.welcome", "Welcome to Architect…") { Preferences.shared.welcome = true }
        add("app.whatsNew", "What's New in Architect…") { WhatsNew.shared.open() }
        add("app.settings", "Open Settings") { openSettings() }
        add("app.quitAll", "Quit and Stop All Terminals") { quitAll() }
        add("view.toggleSidebar", sidebar ? "Hide Sidebar" : "Show Sidebar") { sidebar.toggle() }
        for t in ProjectTab.allCases {
            add("tab.\(t)", t.rawValue, "Tab") { tab = t }
        }
        registerProjectCommands()
        registerThemeCommands()
        menuVersion = registry.revision
    }

    private func registerProjectCommands() {
        registry.replace(source: "projects", with: store.projects.map { p in
            Command(id: "project.go.\(p.id.uuidString)", title: { "Go to Project: \(p.name)" }, run: { selectedProject = p.id.uuidString })
        })
    }

    private func registerThemeCommands() {
        let prefs = Preferences.shared
        registry.replace(source: "themes", with: (Palette.builtIn + prefs.custom).map { p in
            Command(id: "theme.\(p.id)", title: { "Theme: \(p.name)" }, run: { prefs.select(p) })
        })
    }

    private var openFile: String? { tab == .code ? project.flatMap { code.state($0.activePath).active } : nil }

    private func newTerminal(_ place: Terminals.Place) {
        guard let project else { return }
        tab = .sessions
        terminals.newTerminal(in: project.id, place == .here ? nil : place)  // nil: where the placement setting says
    }

    /// Quits the app and the daemon, after asking if that ends any terminal.
    private func quitAll() {
        let n = terminals.sessions.count
        if n > 0 {
            let alert = NSAlert()
            alert.messageText = n == 1 ? "Quit and stop 1 terminal?" : "Quit and stop \(n) terminals?"
            alert.informativeText = "Everything running in them ends, including servers and Claude sessions."
            alert.addButton(withTitle: "Quit and Stop").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        appDelegate.stopTerminals = true
        NSApp.terminate(nil)
    }

    /// Closes the innermost thing: the open file, the browser tab, the focused terminal pane, else the window.
    private func close() {
        // A sheet, the color picker or the Settings window closes itself, never a file or pane in the window behind it.
        if let w = NSApp.keyWindow, w.isSheet || w is NSPanel || w.identifier?.rawValue.contains("Settings") == true { return w.performClose(nil) }
        if Remote.shared.closeInnermost() { return }
        if let project {
            if let file = openFile { return code.close(file, in: project.activePath) }
            if tab == .browser, browser.closeActive(in: project.id) { return }
            if tab == .sessions, let pane = terminals.focusedPane(project.id) { return terminals.hide(pane, in: project.id) }
        }
        NSApp.keyWindow?.performClose(nil)
    }
}
