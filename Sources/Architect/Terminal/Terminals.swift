import SwiftUI
import AppKit
import SwiftTerm

/// One cached terminal: the view, its daemon connection, and the delegate that wires them together.
@MainActor
final class LiveTerminal: TerminalViewDelegate {
    let view: TerminalView
    var conn: TerminalLine?
    /// Set until the first attach. Attaching waits for the view's real size: the daemon replays the session's
    /// saved output, which was drawn for a terminal of that size, and a view still at its default 80 columns
    /// would wrap it into garbage.
    var connect: ((Int, Int) -> TerminalLine?)?
    var onTitle: ((String) -> Void)?
    /// A key typed (or a path dropped) into the terminal. Not for escape sequences: arrow keys, and the mouse and
    /// focus reports a full-screen program asks for, are no answer to a question.
    var onInput: (() -> Void)?
    /// The shell reported its folder (OSC 7).
    var onDirectory: ((String) -> Void)?
    /// ⌘-click on a link.
    var onLink: ((TerminalLinkRequest) -> Void)?
    private var pending: DispatchWorkItem?
    private var painted: Palette?
    private var look: TerminalLook?
    private var size = (cols: 80, rows: 25)  // SwiftTerm's size before the first layout

    init(view: TerminalView) { self.view = view }

    /// Text already on screen changes too, except where a program picked an exact color itself.
    func paint(_ p: Palette) {
        guard painted != p else { return }
        painted = p
        view.nativeBackgroundColor = NSColor(Color(hex: p[.bg]))
        view.nativeForegroundColor = NSColor(Color(hex: p[.text]))
        view.caretColor = NSColor(Color(hex: p[.text]))
        view.selectedTextBackgroundColor = NSColor(Color(hex: p[.selection]))
        view.installColors(p.ansi.map { SwiftTerm.Color(red8: UInt16($0 >> 16 & 0xFF), green8: UInt16($0 >> 8 & 0xFF), blue8: UInt16($0 & 0xFF)) })
    }

    /// Takes the settings, changing only what changed: a new font clears the selection, and a cursor a program chose
    /// stays until the cursor setting itself changes.
    func apply(_ new: TerminalLook) {
        guard look != new else { return }
        let old = look
        look = new
        if old?.fontFamily != new.fontFamily || old?.fontSize != new.fontSize { view.font = new.font }
        if old?.lineHeight != new.lineHeight { view.lineSpacing = CGFloat(new.lineHeight) }
        if old?.cursor != new.cursor { view.setCursorStyle(new.cursor) }
        if old?.scrollback != new.scrollback { view.changeScrollback(new.scrollback) }
        view.bellStyle = new.bellStyle
        view.copyOnSelect = new.copyOnSelect ? .clipboard : .off
        view.optionAsMetaKey = new.optionAsMeta
        view.optionAsMetaKeyForFunctionalKeys = true  // Option-Left and Option-Backspace stay words when Option types characters
        // Drawn by the GPU: with the default renderer a Claude session that animates costs a third of a processor
        // core. Stays on the processor where there is no usable GPU.
        if old?.gpu != new.gpu { try? view.setUseMetal(new.gpu) }
    }

    func attach() {
        pending?.cancel()
        guard conn == nil, let connect else { return }
        self.connect = nil
        conn = connect(size.cols, size.rows)
        conn?.resize(cols: size.cols, rows: size.rows)  // an existing session keeps its old size until told
    }

    /// Attaches once the size has been quiet for `delay`, so a layout pass in several steps attaches at the last one.
    func attachSoon(after delay: Double = 0.1) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.attach() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        conn?.send(data)
        if data.first != 0x1B { onInput?() }
    }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        size = (newCols, newRows)
        if let conn { conn.resize(cols: newCols, rows: newRows) } else { attachSoon() }
    }
    func setTerminalTitle(source: TerminalView, title: String) { onTitle?(title) }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        if let folder = directory.flatMap(TerminalLink.osc7Folder) { onDirectory?(folder) }
    }
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) { onLink?(request) }
    func bell(source: TerminalView) { NSSound.beep() }
    func clipboardCopy(source: TerminalView, content: Data) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(content, forType: .string)
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// A menu item that runs a closure.
private final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}

/// Live terminal sessions (owned by the daemon), the view cache, and which sessions each project shows in panes.
/// Terminal sessions are deliberately not in Store: the daemon is their source of truth.
@MainActor
final class Terminals: ObservableObject {
    @Published private(set) var sessions: [SessionInfo] = []
    /// Project UUID string -> the sessions shown as panes. No entry yet means "default to the first session".
    @Published private(set) var panes: [String: PaneNode] = [:]
    /// Where a session goes in a project's panes: in the focused pane's place, or on a side of it.
    enum Place: String {
        case here, right, below, left, above
        var edge: PaneEdge? {
            switch self {
            case .here: nil
            case .right: .right
            case .below: .bottom
            case .left: .left
            case .above: .top
            }
        }
    }
    @Published private(set) var focused: String?
    /// Project UUID string -> the pane that fills the tab, while one does.
    @Published private(set) var zoomed: [String: String] = [:]
    /// Bumped to force the pane for a session to rebuild its view (after a dropped connection).
    @Published private(set) var epoch: [String: Int] = [:]
    /// The terminal whose name the rename alert asks for (SessionsView shows it).
    @Published var renaming: String?
    /// The terminal being dragged by its pane's header or its sidebar row, so a pane can tell it from dropped text.
    var dragging: String?
    /// What the program in a session calls itself (Claude Code: the session's topic). Opened terminals only:
    /// it is ahead of the daemon's `topic`, which comes with the next poll.
    @Published private var titles: [String: String] = [:]
    /// The folder each opened terminal's shell last reported (OSC 7), ahead of the daemon's `dir`.
    @Published private var folders: [String: String] = [:]
    /// Names given here, until the daemon lists them (or for good, with an older daemon that cannot keep them).
    @Published private var renamed: [String: String] = [:]
    /// Session ids in the owner's order for the sidebar; sessions not in it follow, oldest first. Saved.
    @Published private(set) var order: [String] = []
    /// What Claude Code does in each session, from its hooks. Kept here only: after a restart of the app a status
    /// comes back with the next event.
    @Published private(set) var work: [String: WorkState] = [:]
    /// Whether the title of an opened terminal says Claude works. Ahead of the daemon's `working`, like `titles`.
    @Published private var spinning: [String: Bool] = [:]
    private var live: [String: LiveTerminal] = [:]
    private var started = false
    /// The daemon answered once: before that, every terminal would look gone.
    @Published private(set) var loaded = false
    /// The name of the older copy of the app the daemon still runs from, until the notice about it is closed.
    @Published var outdated: String?
    /// The paired computer these terminals run on; nil for this Mac's, which the daemon has.
    let far: Far?
    /// Terminals of another computer that its own window, or another Mac, shows now instead of this one.
    @Published private(set) var taken: Set<String> = []
    /// Those whose view stopped with a lost connection.
    private var lost: Set<String> = []
    /// Terminals Claude was seen running in since launch. One where it no longer runs has ended its session.
    private var claudeSeen: Set<String> = []
    /// What comes back after the daemon stopped, as last written to disk.
    private var saved: SavedTerminals
    /// The daemon was not there since its last list, so terminals missing from its next one ended with it, not by
    /// themselves.
    var stopped = false
    /// Names of terminals started again, for the daemon once it lists them.
    private var unnamed: [String: String] = [:]
    /// Where Claude sessions are remembered (see Resume). Set by the window.
    weak var store: Store?

    /// Posted with "path", and "line" and "column" when the link had them: SessionsView opens it in the Code tab.
    static let openFile = Notification.Name("Terminals.openFile")
    private var orderFile: URL { supportDir.appendingPathComponent("terminal-order\(files).json") }
    /// Part of the names of the files this is kept in.
    private var files: String { far.map { "-" + $0.id.prefix(16) } ?? "" }

    init(far: Far? = nil) {
        self.far = far
        saved = SavedTerminals()
        saved = SavedTerminals.load(files)
        order = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: orderFile))) ?? []
        panes = saved.panes
    }

    /// Starts the daemon if needed, then polls the session list (titles change as programs start).
    func start() {
        guard !started else { return }
        started = true
        // Coming back to the app is looking at what is on screen. A click inside a terminal focuses its pane (TerminalView's becomeFirstResponder is not open to override).
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            var v = e.window?.contentView?.hitTest(e.locationInWindow)
            while let cur = v, !(cur is TerminalView) { v = cur.superview }
            if let v, let id = self?.live.first(where: { $0.value.view === v })?.key {
                DispatchQueue.main.async { self?.focus(id) }
            }
            return e
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.work.keys.filter { self?.inView($0) == true }.forEach { self?.seen($0) } }
        }
        // Panes and folders changed since the last poll.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.keep() }
        }
        guard far == nil else { return }  // the computer tells what changes, and the keys are taken care of below, once
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let c = self.command(for: e) else { return e }
            CommandRegistry.shared.run(c)
            return nil
        }
        registerCommands()
        // Hook events come from Store, which receives them.
        NotificationCenter.default.addObserver(forName: HookServer.received, object: nil, queue: .main) { [weak self] n in
            let payload = n.userInfo as? [String: Any] ?? [:]
            MainActor.assumeIsolated { self?.hook(payload) }
        }
        Task {
            (stopped, outdated) = await Task.detached {
                let ran = DaemonClient.list() != nil
                DaemonClient.ensureRunning()
                return (!ran, DaemonClient.replaceOutdated())
            }.value
            while true {
                await refresh()
                await pollPause(2)  // ponytail: polling, not pushed by the daemon
            }
        }
    }

    /// A project's sessions in the sidebar's order.
    func sessions(of project: UUID) -> [SessionInfo] { ranked(sessions.filter { $0.project == project.uuidString }) }

    private func ranked<T: Identifiable>(_ list: [T]) -> [T] where T.ID == String {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return list.enumerated()
            .sorted { (rank[$0.element.id] ?? .max, $0.offset) < (rank[$1.element.id] ?? .max, $1.offset) }.map(\.element)
    }

    /// Puts a terminal where `target` is in its project's list (a drag in the sidebar), and saves the order.
    func moveTerminal(_ id: String, to target: String, in project: UUID) {
        let ids = sessions(of: project).moving(id, to: target).map(\.id)
        guard ids != sessions(of: project).map(\.id) else { return }
        order = ids + order.filter { !ids.contains($0) }
        saveOrder()
    }

    private func saveOrder() {
        guard let data = try? JSONEncoder().encode(order) else { return }
        try? data.write(to: orderFile, options: .atomic)
    }

    // MARK: Names

    /// The name shown for a session: the one the owner gave it; else a Claude session's topic once it has one; else,
    /// for a shell, its folder (it follows `cd`); else the program's name.
    func name(_ s: SessionInfo) -> String {
        Self.name(custom: customName(s), title: s.title, topic: titles[s.id] ?? s.topic, folder: folder(s), shell: isShell(s))
    }

    static func name(custom: String?, title: String, topic: String?, folder: String, shell: Bool, home: String = NSHomeDirectory()) -> String {
        if let custom, !custom.isEmpty { return custom }
        if title == "claude" { return topic ?? title }
        guard shell else { return title }
        return folder == home ? "~" : (folder as NSString).lastPathComponent
    }

    func customName(_ s: SessionInfo) -> String? { (renamed[s.id] ?? s.name).flatMap { $0.isEmpty ? nil : $0 } }

    /// Whether the name says more than the program: then the sidebar leaves out the folder.
    func isNamed(_ s: SessionInfo) -> Bool { customName(s) != nil || (s.title == "claude" && name(s) != "claude") }

    /// The shell's current folder: as it reported it, else as the daemon reads it, else where it started.
    func folder(_ s: SessionInfo) -> String { folders[s.id] ?? s.dir ?? s.cwd }

    /// The shell is in front: from the daemon, or (an older one) by the program's name.
    func isShell(_ s: SessionInfo) -> Bool { s.busy.map { !$0 } ?? Self.shells.contains(s.title) }

    /// An empty name gives the terminal back its automatic one.
    func rename(_ id: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        renamed[id] = name
        if let far { return far.send("rename_terminal", ["id": id, "name": name.isEmpty ? "Terminal" : name]) }
        Task.detached { DaemonClient.rename(id, name) }
    }

    // MARK: Work status

    /// One hook event. It counts only with the id of the terminal it came from, which the daemon puts in every
    /// terminal's environment and the hook command sends along: Claude sessions in one folder are told apart by it.
    func hook(_ payload: [String: Any]) {
        guard let id = payload["architect_terminal"] as? String, !id.isEmpty else { return }
        if isNested(payload) { return }
        let s = sessions.first { $0.id == id }
        if payload["hook_event_name"] as? String == "UserPromptSubmit" { Notices.shared.withdraw(id) }
        if let s, payload["hook_event_name"] as? String == "SessionStart" { claudeStarted(payload, in: s) }
        guard var next = WorkState.after(payload, work[id]) else { return }
        if !next.seen, inView(id) { next.seen = true }
        if work[id] != next { work[id] = next }
    }

    /// From a Claude that Claude itself started (`claude -p` from a tool call): it has the terminal's id in its environment too.
    func isNested(_ payload: [String: Any]) -> Bool {
        guard let s = sessions.first(where: { $0.id == payload["architect_terminal"] as? String }), let pids = payload[HookServer.pidsKey] as? [Int] else { return false }
        return pids.prefix(while: { $0 != s.pid }).filter(Resume.isClaude).count > 1
    }

    func set(_ new: WorkState, of id: String) {
        var new = new
        if !new.seen, inView(id) { new.seen = true }
        if work[id] != new { work[id] = new }
    }

    /// A Claude there started a session, see `claudeStarted`.
    func farStarted(_ session: String, in id: String) {
        if let s = sessions.first(where: { $0.id == id }) { claudeStarted(["session_id": session], in: s) }
    }

    /// The owner typed into a terminal that waited for an answer: that was the answer, and Claude carries on.
    func typed(_ id: String) {
        if work[id]?.status == .needsInput { work[id] = WorkState(status: .working) }
    }

    /// The terminal was in view: a finished turn is no longer new, an exited Claude is forgotten.
    func seen(_ id: String) {
        Notices.shared.withdraw(id)
        guard var w = work[id], !w.seen else { return }
        w.seen = true
        work[id] = w.status == .exited ? nil : w
    }

    /// What the hooks said, else what the daemon sees: a Claude dialog its hooks do not report (folder trust), Claude
    /// working in a project without our hooks (its title says so), or another program running.
    func mark(_ id: String) -> WorkMark? {
        let s = sessions.first { $0.id == id }
        if s?.asking == true { return .needsInput }
        if let m = work[id]?.mark { return m }
        if s?.title == "claude" { return (spinning[id] ?? s?.working) == true ? .working : .idle }
        return s?.busy == true ? .running : nil
    }

    /// For a folded project: the most urgent mark among its terminals, and how many wait for an answer.
    func rollUp(_ project: UUID) -> (mark: WorkMark, needsInput: Int)? {
        WorkMark.rollUp(sessions(of: project).compactMap { mark($0.id) })
    }

    /// Shown as a pane of the project on screen, on its Sessions tab, while the app is in front.
    func inView(_ id: String) -> Bool {
        guard NSApp?.isActive == true, let current else { return false }
        return paneIDs(current.project).contains(id)
    }

    /// The project on screen with its Sessions tab in front, and its focused pane.
    var current: (project: UUID, pane: String)? {
        guard UserDefaults.standard.string(forKey: "tab") == ProjectTab.sessions.rawValue,
              let project = Remote.project, let pane = focusedPane(project) else { return nil }
        return (project, pane)
    }

    /// What the daemon names a session whose shell is in front again (see Daemon.Session.foreground).
    private static let shells: Set<String> = ["zsh", "bash", "fish", "sh", "dash", "ksh", "tcsh", "nu",
                                              URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "zsh").lastPathComponent]

    // MARK: Resume

    /// The Claude in a terminal started a session: remembered, so it can be resumed when its terminal is gone.
    private func claudeStarted(_ payload: [String: Any], in s: SessionInfo) {
        guard let session = payload["session_id"] as? String, UUID(uuidString: session) != nil,
              let project = UUID(uuidString: s.project), let p = store?.projects.first(where: { $0.id == project }) else { return }
        remember(session, in: s.id, project: p, cwd: payload["cwd"] as? String ?? s.cwd, command: p.claude, name: nil, task: nil)
        claudeSeen.insert(s.id)
    }

    private func remember(_ session: String, in terminal: String, project: Project, cwd: String, command: String, name: String?, task: UUID?) {
        guard let store, let i = store.projects.firstIndex(where: { $0.id == project.id }) else { return }
        store.projects[i].claudeSessions = Resume.record(store.projects[i].claudeSessions ?? [], session: session, terminal: terminal,
                                                         cwd: cwd, command: command, name: name, task: task)
    }

    /// Claude sessions of the project whose terminal is gone while Claude ran in it.
    func resumable(_ project: Project) -> [ClaudeSession] {
        loaded ? project.resumable(live: Set(sessions.map(\.id)).union(live.keys)) : []
    }

    /// The Claude session that waits in the pane `id` to be resumed: its terminal ended with the daemon.
    func waiting(_ id: String, in project: Project) -> ClaudeSession? { resumable(project).first { $0.terminal == id } }

    /// The daemon has the terminal, or was just asked to start it.
    private func exists(_ id: String) -> Bool { live[id] != nil || sessions.contains { $0.id == id } }

    /// Whether the session's terminal still runs it.
    func isOpen(_ c: ClaudeSession) -> Bool { c.running && exists(c.terminal) }

    /// Shows the session's terminal if it still runs, else starts `claude --resume` for it in a new terminal: in the
    /// pane that waits for it, or in the focused pane's place. Returns the terminal, nil if the daemon could not be
    /// reached.
    @discardableResult
    func resume(_ c: ClaudeSession, in project: Project) -> String? {
        if isOpen(c) { show(c.terminal, in: project.id); return c.terminal }
        guard let line = Resume.line(c) else { return nil }
        let id = c.running ? c.terminal : UUID().uuidString  // the gone terminal's id keeps its pane, name and place
        let cwd = far != nil || FileManager.default.fileExists(atPath: c.cwd) ? c.cwd : project.activePath
        if far != nil {
            taken.remove(id)
            live[id] = nil
            epoch[id, default: 0] += 1
        }
        _ = view(for: id, project: project.id, root: project.path, cwd: cwd, claude: ["--resume", c.id], attachNow: true)
        guard let conn = live[id]?.conn else { live[id] = nil; return nil }
        if far == nil { conn.send(Array(line.utf8)[...]) }
        remember(c.id, in: id, project: project, cwd: c.cwd, command: c.command, name: c.name, task: c.task)
        rename(again: id)
        show(id, in: project.id)
        Task { try? await Task.sleep(for: .milliseconds(400)); await refresh() }
        return id
    }

    /// Drops a gone session from the resumable ones. It stays known to its task.
    func dismiss(_ c: ClaudeSession) {
        setRunning(false, terminals: [c.terminal], only: c.id)
        if !exists(c.terminal) { forget(c.terminal) }  // the pane that waited for it
    }

    private func setRunning(_ running: Bool, terminals ids: Set<String>, only session: String? = nil) {
        guard let store, !ids.isEmpty else { return }
        var projects = store.projects
        for p in projects.indices {
            guard var list = projects[p].claudeSessions else { continue }
            for i in list.indices where ids.contains(list[i].terminal) && list[i].running != running && (session == nil || list[i].id == session) {
                list[i].running = running
            }
            projects[p].claudeSessions = list
        }
        if projects != store.projects { store.projects = projects }
    }

    /// Keeps what is remembered of Claude sessions in step with the terminals: one whose Claude has exited is
    /// done, and a running one takes its terminal's topic as name.
    private func track(_ list: [SessionInfo]) {
        guard let store else { return }
        let first = !loaded
        var projects = store.projects
        for s in list {
            guard let p = projects.firstIndex(where: { $0.id.uuidString == s.project }),
                  let i = projects[p].claudeSessions?.lastIndex(where: { $0.terminal == s.id && $0.running }) else { continue }
            if s.title == "claude" {
                claudeSeen.insert(s.id)
                let name = self.name(s)
                if name != "claude", projects[p].claudeSessions![i].name != name { projects[p].claudeSessions![i].name = name }
            } else if far == nil ? first || claudeSeen.contains(s.id) : work[s.id]?.status == .exited {
                claudeSeen.remove(s.id)
                projects[p].claudeSessions![i].running = false
            }
        }
        if projects != store.projects { store.projects = projects }
    }

    // MARK: Coming back

    /// Writes down the terminals and panes, if they changed: those the daemon lists, those just started again, and
    /// those whose Claude waits to be resumed.
    private func keep() {
        guard loaded else { return }
        let listed = Set(sessions.map(\.id))
        let rest = saved.terminals.filter { t in
            !listed.contains(t.id) && (live[t.id] != nil || store?.projects.contains { waiting(t.id, in: $0) != nil } == true)
        }
        let all = sessions.map { SavedTerminals.Terminal(id: $0.id, project: $0.project, folder: folder($0), name: customName($0)) } + rest
        let now = SavedTerminals(terminals: ranked(all), panes: panes)
        guard now != saved else { return }
        saved = now
        now.save(files)
    }

    /// Takes the saved terminals that come back out of `gone`. With `shells` (the daemon had stopped) each starts again
    /// in its folder, under its id, so its pane, name and place hold; what ran in it does not. One that Claude ran in
    /// is not started: it keeps its pane, which offers Resume.
    private func bringBack(from gone: inout Set<String>, shells: Bool) {
        for t in saved.terminals where gone.contains(t.id) {
            guard let p = store?.projects.first(where: { $0.id.uuidString == t.project }) else { continue }
            if waiting(t.id, in: p) == nil {
                guard shells else { continue }
                var isFolder: ObjCBool = false
                let there = FileManager.default.fileExists(atPath: t.folder, isDirectory: &isFolder) && isFolder.boolValue
                _ = view(for: t.id, project: p.id, root: p.path, cwd: there ? t.folder : p.activePath, attachNow: true)
                if live[t.id]?.conn == nil { live[t.id] = nil }
                rename(again: t.id)
                epoch[t.id, default: 0] += 1  // a pane still shows the view of the terminal that ended
            }
            gone.remove(t.id)
        }
        guard shells else { return }
        let ids = saved.terminals.map(\.id).filter { !gone.contains($0) }
        order = ids + order.filter { !ids.contains($0) }
        saveOrder()
        Task { try? await Task.sleep(for: .milliseconds(400)); await refresh() }
    }

    /// A terminal started again has the name it had. The daemon is told once it lists the terminal.
    private func rename(again id: String) {
        guard let name = saved.terminals.first(where: { $0.id == id })?.name else { return }
        renamed[id] = name
        unnamed[id] = name
    }

    /// Types dropped files into a terminal as a paste, and focuses it.
    func paste(files paths: [String], into id: String) {
        guard !paths.isEmpty, let view = live[id]?.view else { return }
        if far != nil { return Toast.shared.show("That file is on this Mac, not on the computer of this terminal", icon: "exclamationmark.triangle") }
        view.pasteText(paths.map { DropFiles.escape($0) + " " }.joined())
        focus(id)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Panes

    /// The project's panes; nil when none is shown. Before the first change, the first session.
    func layout(_ project: UUID) -> PaneNode? {
        if let layout = panes[project.uuidString] { return layout.ids.isEmpty ? nil : layout }
        return sessions(of: project).first.map { PaneNode(id: "first", pane: $0.id) }
    }

    private func setLayout(_ layout: PaneNode?, _ project: UUID) { panes[project.uuidString] = layout ?? PaneNode.none }

    func paneIDs(_ project: UUID) -> [String] { layout(project)?.ids ?? [] }

    /// The pane that has focus in a project: the focused session if it is shown there, else the first pane.
    func focusedPane(_ project: UUID) -> String? {
        let ids = paneIDs(project)
        return focused.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
    }

    /// The pane that fills the project's tab, if one does.
    func zoomedPane(_ project: UUID) -> String? {
        zoomed[project.uuidString].flatMap { paneIDs(project).contains($0) ? $0 : nil }
    }

    /// Focusing another pane ends a zoom: the zoomed pane would hide it.
    func focus(_ id: String) {
        for (key, z) in zoomed where z != id && panes[key]?.contains(id) == true { zoomed[key] = nil }
        if focused != id { focused = id }
    }

    /// Shows a session in the focused pane, or in a new pane on the `split` side of it.
    func show(_ id: String, in project: UUID, split: Place = .here) {
        guard paneIDs(project).contains(id) else { return put(id, split, in: project) }
        panes[project.uuidString] = layout(project)
        focus(id)
    }

    /// Puts a session into the project's panes, relative to the focused one, and focuses it. A split takes half of
    /// the focused pane's room; in its place, the new one takes all of it.
    private func put(_ id: String, _ place: Place, in project: UUID) {
        guard let tree = layout(project), let target = focusedPane(project) else { return settle(.leaf(id), id, project) }
        if let edge = place.edge { settle(tree.inserting(id, at: target, edge), id, project) }
        else { settle(tree.replacing(target, with: id), id, project) }
    }

    private func settle(_ layout: PaneNode, _ id: String, _ project: UUID) {
        panes[project.uuidString] = layout
        zoomed[project.uuidString] = nil
        focused = id
    }

    func hide(_ id: String, in project: UUID) {
        let tree = layout(project)?.without(id)
        setLayout(tree, project)
        if zoomed[project.uuidString] == id { zoomed[project.uuidString] = nil }
        if focused == id { focused = tree?.ids.last }
    }

    /// A terminal dragged onto the `edge` of a pane: a pane by its header, or a terminal of the project from the
    /// sidebar, shown there if it was not yet.
    func move(_ id: String, to target: String, _ edge: PaneEdge, in project: UUID) {
        guard id != target, let tree = layout(project), tree.contains(target) else { return }
        if tree.contains(id) {
            panes[project.uuidString] = tree.moving(id, to: target, edge)
        } else {
            guard sessions(of: project).contains(where: { $0.id == id }) else { return }
            panes[project.uuidString] = tree.inserting(id, at: target, edge)
        }
        zoomed[project.uuidString] = nil
        focus(id)
    }

    /// Moves the gap after child `index` of the split `split`: `first` is the share the child before it gets of the
    /// room the two have together.
    func share(_ project: UUID, split: String, at index: Int, _ first: Double) {
        panes[project.uuidString] = layout(project)?.resizing(split, at: index, first)
    }

    func equalize(_ project: UUID) { panes[project.uuidString] = layout(project)?.equalized }

    /// The focused pane fills the tab, or no longer does.
    func toggleZoom(_ project: UUID) {
        guard zoomed[project.uuidString] == nil else { zoomed[project.uuidString] = nil; return }
        guard paneIDs(project).count > 1, let pane = focusedPane(project) else { return }
        panes[project.uuidString] = layout(project)
        zoomed[project.uuidString] = pane
    }

    /// Focuses the pane beside the focused one on `edge`, or `step` places on in reading order.
    func focusPane(_ edge: PaneEdge? = nil, step: Int = 1, in project: UUID) {
        guard let from = focusedPane(project), let tree = layout(project) else { return }
        if let to = edge.map({ tree.neighbour(of: from, $0) }) ?? tree.next(after: from, by: step) { show(to, in: project) }
    }

    /// Moves the focused pane past its neighbour on `edge`.
    func movePane(_ edge: PaneEdge, in project: UUID) {
        guard let from = focusedPane(project), let to = layout(project)?.neighbour(of: from, edge) else { return }
        move(from, to: to, edge, in: project)
    }

    /// New shell in the project's folder, where the setting puts it unless `place` says: in the focused pane's place
    /// (the terminal that was there keeps running in the sidebar), or beside or below the pane `from` (or the focused one).
    func newTerminal(in project: UUID, _ place: Place? = nil, from: String? = nil) {
        guard mayRun() else { return }
        let id = UUID().uuidString
        if let from { focused = from }
        put(id, place ?? Place(rawValue: Preferences.shared[.terminalNewPlacement]) ?? .here, in: project)
        Task { try? await Task.sleep(for: .milliseconds(400)); await refresh() }
    }

    /// Starts Claude (the project's command for it) on a prompt in a new terminal in the project's folder. The terminal shows up in the
    /// sidebar; it becomes a pane when picked there. Returns nil if the daemon could not be reached.
    @discardableResult
    func startClaude(in project: Project, prompt: String, with: String = "", name: String? = nil, task: UUID? = nil) -> String? {
        guard mayRun() else { return nil }
        let id = UUID().uuidString
        if far != nil {
            let session = UUID().uuidString.lowercased()
            let args = ["--session-id", session] + Self.farPrompt(prompt, task: task.flatMap(project.tasks.task), in: project, with: with)
            _ = view(for: id, project: project.id, root: project.path, cwd: project.activePath, claude: args, attachNow: true)
            remember(session, in: id, project: project, cwd: project.activePath, command: project.claude,
                     name: name ?? String(prompt.prefix { $0 != "\n" }.prefix(80)), task: task)
            return id
        }
        // The prompt goes through a file: typed straight into the shell, a long plan would overflow the
        // terminal's 1024-byte input line and any quote in it would need escaping.
        let dir = supportDir.appendingPathComponent("prompts", isDirectory: true)
        let file = dir.appendingPathComponent("\(id).txt")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let session = UUID()
        let launch = SendWith.launch(with, prompt: prompt, file: file.path, claude: project.claude, session: session)
        guard (try? launch.text.write(to: file, atomically: true, encoding: .utf8)) != nil else { return nil }
        _ = view(for: id, project: project.id, root: project.path, cwd: project.activePath, attachNow: true)  // attaching creates the session
        guard let conn = live[id]?.conn else { live[id] = nil; return nil }
        conn.send(Array(launch.line.utf8)[...])  // the file is gone before claude starts
        remember(session.uuidString.lowercased(), in: id, project: project, cwd: project.activePath, command: project.claude,
                 name: name ?? String(prompt.prefix { $0 != "\n" }.prefix(80)), task: task)
        Task { try? await Task.sleep(for: .milliseconds(400)); await refresh() }
        return id
    }

    /// Ends a terminal. A Claude session in it was ended on purpose, so it is not offered for resuming.
    func kill(_ id: String) {
        setRunning(false, terminals: [id])
        guard exists(id) else { return forget(id) }  // a pane whose Claude waited to be resumed
        Task {
            if let far { _ = try? await far.ask("close_terminal", ["id": id]) } else { await Task.detached { DaemonClient.kill(id) }.value }
            await refresh()
        }
    }

    /// Ends a terminal; with "Ask before ending a busy terminal" on, asks first while a program other than the
    /// shell is in front (as the daemon sees it now, not at the last poll).
    func end(_ id: String) {
        guard Preferences.shared[.generalConfirmCloseRunning] else { return kill(id) }
        Task {
            let now = await list()
            guard let s = (now ?? sessions).first(where: { $0.id == id }), !isShell(s) else { return kill(id) }
            let alert = NSAlert()
            alert.messageText = "End \(name(s))?"
            alert.informativeText = "\(s.title) is still running in it, and ends with it."
            alert.addButton(withTitle: "End Terminal").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn { kill(id) }
        }
    }

    func killAll(in project: UUID) {
        for s in sessions(of: project) { kill(s.id) }
        panes[project.uuidString] = nil
    }

    // MARK: Terminal views

    /// The cached view for a session, attaching to the daemon (which creates the session if new) on first use.
    /// `root` is the project's folder, for its own settings.
    /// `claude`: what Claude starts with in a new terminal of another computer.
    func view(for id: String, project: UUID, root: String, cwd: String, claude: [String]? = nil, attachNow: Bool = false) -> TerminalView {
        if let l = live[id] { return l.view }
        let look = TerminalLook.current
        let view = TerminalView(frame: .zero, font: look.font, options: TerminalOptions(cursorStyle: look.cursor, scrollback: look.scrollback))
        view.findBarProvider = { FindBar() }
        let l = LiveTerminal(view: view)
        l.paint(Theme.palette)
        l.apply(look)
        view.terminalDelegate = l
        view.menu = menu(id, project, view)
        live[id] = l
        l.onInput = { [weak self] in self?.typed(id) }
        l.onTitle = { [weak self] title in
            let topic = Daemon.topic(of: title), working = Daemon.working(title)
            DispatchQueue.main.async {
                guard let self else { return }
                if let topic, self.titles[id] != topic { self.titles[id] = topic }
                if self.spinning[id] != working { self.spinning[id] = working }
            }
        }
        if far == nil { l.onDirectory = { [weak self] folder in if self?.folders[id] != folder { self?.folders[id] = folder } } }
        l.onLink = { [weak self] request in self?.open(request, from: id, cwd: cwd) }
        let launch = DaemonClient.launch(project: root)
        l.connect = far.map { far in { [weak self, weak view] cols, rows in
            FarLine(far: far, id: id, project: far.project(project) ?? "", name: claude == nil ? "Terminal" : "Claude", folder: FarPath.split(cwd)?.there ?? "",
                    claude: claude, cols: cols, rows: rows, onData: { view?.feed(byteArray: $0[...]) }, onEnd: { self?.farEnded(id, $0) })
        } } ?? { [weak self, weak view, weak l] cols, rows in
            Attached(id: id, project: project.uuidString, cwd: cwd, cols: cols, rows: rows, launch: launch, onData: { bytes in
                DispatchQueue.main.async { view?.feed(byteArray: bytes[...]) }
            }, onClose: {
                DispatchQueue.main.async { if let self, let l { self.connectionClosed(id, l) } }
            })
        }
        // 0.3 s is the fallback for a view whose real size happens to be the default, so sizeChanged never fires.
        if attachNow { l.attach() } else { l.attachSoon(after: 0.3) }
        return view
    }

    func paint(_ id: String, _ palette: Palette) { live[id]?.paint(palette) }
    func apply(_ id: String, _ look: TerminalLook) { live[id]?.apply(look) }

    /// Whether the key focus is in one of the terminals (or its find bar).
    func hasKeyFocus(in window: NSWindow) -> Bool {
        guard let r = window.firstResponder as? NSView else { return false }
        return live.values.contains { r === $0.view || r.isDescendant(of: $0.view) }
    }

    func showsTerminals(in window: NSWindow) -> Bool { live.values.contains { $0.view.window === window } }

    /// Another window shows it now, or it could not be opened.
    private func farEnded(_ id: String, _ end: FarLine.End) {
        switch end {
        case .taken: taken.insert(id)
        case .failed(let why):
            Toast.shared.show(why, icon: "exclamationmark.triangle")
            forget(id)
        }
    }

    /// Shows a terminal here that another window took.
    func takeBack(_ id: String) {
        taken.remove(id)
        renew([id])
    }

    /// The connection was lost, and every view with it.
    func farLost() {
        lost.formUnion(live.keys)
        live.values.forEach { $0.conn?.close() }
    }

    /// Views again after a lost connection. Showing a terminal takes it from the computer's own window, so this waits
    /// until the owner is at this Mac.
    func farBack() {
        guard !lost.isEmpty else { return }
        let ids = lost.subtracting(taken)
        lost = []
        renew(ids)
    }

    private func renew(_ ids: Set<String>) {
        for id in ids {
            live[id] = nil
            epoch[id, default: 0] += 1
        }
    }

    /// ⌘-click: a web address opens in the browser (SwiftTerm asks first for other schemes), a file in the Code
    /// tab at its line, a folder in the Finder.
    private func open(_ request: TerminalLinkRequest, from id: String, cwd: String) {
        let here = sessions.first { $0.id == id }.map(folder) ?? cwd
        switch TerminalLink.resolve(request.link, cwd: here) {
        case .web(let address):
            guard let url = URL(string: address), let computer = Remote.shared.computer(far), url.scheme?.hasPrefix("http") == true else { return request.openDefault(address) }
            computer.browse(url)
        case .file(let path, let line, let column):
            var info: [String: Any] = ["path": path]
            info["line"] = line
            info["column"] = column
            NotificationCenter.default.post(name: Self.openFile, object: nil, userInfo: info)
        case .folder where far != nil: NSSound.beep()
        case .folder(let path): NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        case nil: NSSound.beep()
        }
    }

    /// ⌘F: SwiftTerm's search, with our bar.
    func find(_ id: String) {
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        live[id]?.view.performTextFinderAction(item)
    }

    /// Empties the screen and the scrollback; the shell then draws its prompt again (Control-L), a full-screen
    /// program its screen.
    /// ponytail: the daemon's replay keeps the old output, so reopening the app brings it back
    func clear(_ id: String) {
        guard let l = live[id] else { return }
        l.view.feed(text: "\u{1b}[H\u{1b}[2J\u{1b}[3J")
        l.conn?.send([0x0C])
    }

    /// The right-click menu of a terminal.
    private func menu(_ id: String, _ project: UUID, _ view: TerminalView) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ run: @escaping () -> Void) {
            let action = MenuAction(run)
            let item = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
            item.target = action
            item.representedObject = action  // the target is weak
            menu.addItem(item)
        }
        func standard(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = view
            menu.addItem(item)
        }
        standard("Copy", #selector(TerminalView.copy(_:)))
        standard("Paste", #selector(TerminalView.paste(_:)))
        standard("Select All", #selector(NSResponder.selectAll(_:)))
        menu.addItem(.separator())
        add("Clear") { [weak self] in self?.clear(id) }
        add("Find…") { [weak self] in self?.find(id) }
        menu.addItem(.separator())
        add("Split Right") { [weak self] in self?.newTerminal(in: project, .right, from: id) }
        add("Split Down") { [weak self] in self?.newTerminal(in: project, .below, from: id) }
        menu.addItem(.separator())
        add("Rename…") { [weak self] in self?.renaming = id }
        add("Close") { [weak self] in self?.hide(id, in: project) }
        add("Kill Terminal…") { [weak self] in self?.end(id) }
        return menu
    }

    private func connectionClosed(_ id: String, _ l: LiveTerminal) {
        guard live[id] === l else { return }  // we closed it ourselves
        Task { await refresh(eof: id) }
    }

    func refresh(eof: String? = nil) async {
        guard let new = await list() else { stopped = far == nil; return }
        update(new, eof: eof)
    }

    private func list() async -> [SessionInfo]? {
        if let far { return await farList(far) }
        return await Task.detached { DaemonClient.list() }.value
    }

    /// Takes a session list from the daemon.
    func update(_ new: [SessionInfo], eof: String? = nil) {
        let newIDs = Set(new.map(\.id)), first = !loaded, ended = stopped
        stopped = false
        var gone = Set(sessions.map(\.id) + (first ? saved.terminals.map(\.id) : [])).subtracting(newIDs)
        if let eof, !newIDs.contains(eof) { gone.insert(eof) }
        if new != sessions { sessions = new }
        track(new)
        if first { loaded = true }
        for id in gone { drop(id) }
        if first || ended { bringBack(from: &gone, shells: ended) }
        for id in gone { closePane(id) }
        for s in new { if let name = unnamed.removeValue(forKey: s.id) { rename(s.id, to: name) } }
        keep()
        let known = Set(saved.terminals.map(\.id)), kept = order.filter(known.contains)
        if kept != order { order = kept; saveOrder() }
        for s in new where renamed[s.id] == s.name ?? "" { renamed[s.id] = nil }  // the daemon has it
        // Claude Code has no hook that is sure to run when it ends (a crash, a kill), so the shell in front again
        // says it. Not for a few seconds after an event: this list may be older than the Claude that sent it.
        for s in new where far == nil && isShell(s) {
            if let w = work[s.id], w.status != .exited, Date().timeIntervalSince(w.at) > 3 {
                work[s.id] = inView(s.id) ? nil : WorkState(status: .exited, seen: false)
            }
        }
        if let eof, newIDs.contains(eof) {  // we were dropped but the session lives: re-attach with a fresh view
            live[eof] = nil
            epoch[eof, default: 0] += 1
        }
    }

    private func forget(_ id: String) {
        drop(id)
        closePane(id)
    }

    /// Lets go of a gone terminal's view and what was known of it.
    private func drop(_ id: String) {
        if let l = live.removeValue(forKey: id) { l.conn?.close() }
        titles[id] = nil
        folders[id] = nil
        renamed[id] = nil
        work[id] = nil
        spinning[id] = nil
        claudeSeen.remove(id)
        taken.remove(id)
        lost.remove(id)
    }

    private func closePane(_ id: String) {
        for (key, layout) in panes where layout.contains(id) { panes[key] = layout.without(id) ?? .none }
        for (key, z) in zoomed where z == id { zoomed[key] = nil }
        if focused == id { focused = nil }
    }
}
