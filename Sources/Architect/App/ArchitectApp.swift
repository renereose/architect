import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var code: CodeModel?
    /// Set by "Quit and Stop All Terminals"; cleared when that quit is cancelled, so a later plain quit keeps them.
    var stopTerminals = false

    /// Quitting with unsaved files asks first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let code, !code.dirty.isEmpty else { return .terminateNow }
        let names = code.dirty.map { ($0 as NSString).lastPathComponent }.sorted()
        let alert = NSAlert()
        alert.messageText = names.count == 1 ? "Save your changes to \(names[0])?" : "Save your changes to \(names.count) files?"
        alert.informativeText = (names.count == 1 ? "" : names.joined(separator: ", ") + ". ") + "They are lost if you quit without saving."
        alert.addButton(withTitle: names.count == 1 ? "Save" : "Save All")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit Without Saving").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertThirdButtonReturn: return .terminateNow
        case .alertFirstButtonReturn:
            // Quits again once everything is written; a file that could not be saved keeps the app open.
            Task { if await code.saveAll() { sender.terminate(nil) } else { stopTerminals = false; code.reportUnsaved() } }
            return .terminateCancel
        default:
            stopTerminals = false
            return .terminateCancel
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if stopTerminals { DaemonClient.quit() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed so the window comes to the front when launched with `swift run`.
        NSApp.setActivationPolicy(.regular)
        Preferences.shared.applyAppearance()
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
    @AppStorage("tab") private var tab: ProjectTab = .tasks
    @AppStorage("sidebar") private var sidebar = true
    @AppStorage("selectedProject") private var selectedProject = ""
    private var project: Project? { store.projects.first { $0.id.uuidString == selectedProject } }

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
                .onAppear { appDelegate.code = code }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            // Menu commands, so the shortcuts work while a terminal or a web view has focus. None is ever disabled:
            // SwiftUI does not refresh that in time, and a key press on a stale disabled item is lost.
            CommandGroup(replacing: .newItem) {
                Button("New File") { if let project { code.newUntitled(in: project.activePath); tab = .code } }.keyboardShortcut("n")
                Button("New Window") { openWindow(id: "main") }.keyboardShortcut("n", modifiers: [.command, .shift])
                Divider()
                Button(tab == .browser ? "New Browser Tab" : "New Terminal") {
                    if tab == .browser, let project { browser.newTab(in: project.id) } else { newTerminal(.here) }
                }.keyboardShortcut("t")
                Button("Split Terminal Right") { newTerminal(.right) }.keyboardShortcut("d")
                Button("Split Terminal Down") { newTerminal(.below) }.keyboardShortcut("d", modifiers: [.command, .shift])
                Button("Go to File…") { if project != nil { tab = .code; code.quickOpen = true } }.keyboardShortcut("p")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Close", action: close).keyboardShortcut("w")
                Button("Save") { if let file = openFile, code.dirty.contains(file) || code.untitled.contains(file) { Task { await code.save(file) } } }.keyboardShortcut("s")
            }
            CommandGroup(replacing: .help) {
                Button("Welcome to Architect…") { Preferences.shared.welcome = true }
            }
            CommandGroup(after: .appTermination) {
                Button("Quit and Stop All Terminals", action: quitAll)
            }
            CommandGroup(before: .sidebar) {
                Button(sidebar ? "Hide Sidebar" : "Show Sidebar") { sidebar.toggle() }.keyboardShortcut("b")
                Button(Preferences.shared.tabNames ? "Hide Tab Names" : "Show Tab Names") { Preferences.shared.tabNames.toggle() }
                Divider()
                ForEach(Array(ProjectTab.allCases.enumerated()), id: \.element) { i, t in
                    let button = Button(t.rawValue) { tab = t }
                    if i < 9 { button.keyboardShortcut(KeyEquivalent(Character(String(i + 1)))) } else { button }
                }
                Divider()
            }
        }
        Settings {
            TabView {
                GeneralSettingsView().tabItem { Label("General", systemImage: "gearshape") }
                ThemeSettingsView().tabItem { Label("Themes", systemImage: "paintpalette") }
                ConnectClaudeView().padding(24).frame(width: 720, alignment: .leading).background(Theme.bg)
                    .tabItem { Label("Claude Code", systemImage: "asterisk") }
            }
            .environmentObject(store)
        }
    }

    private var openFile: String? { tab == .code ? project.flatMap { code.state($0.activePath).active } : nil }

    private func newTerminal(_ place: Terminals.Place) {
        guard let project else { return }
        tab = .sessions
        terminals.newTerminal(in: project.id, place)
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
        if let project {
            if let file = openFile { return code.close(file, in: project.activePath) }
            if tab == .browser, browser.closeActive(in: project.id) { return }
            if tab == .sessions, let pane = terminals.focusedPane(project.id) { return terminals.hide(pane, in: project.id) }
        }
        NSApp.keyWindow?.performClose(nil)
    }
}
