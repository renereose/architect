import SwiftUI
import AppKit
import SwiftTerm

/// One cached terminal: the view, its daemon connection, and the delegate that wires them together.
@MainActor
final class LiveTerminal: TerminalViewDelegate {
    let view: TerminalView
    var conn: Attached?
    /// Set until the first attach. Attaching waits for the view's real size: the daemon replays the session's
    /// saved output, which was drawn for a terminal of that size, and a view still at its default 80 columns
    /// would wrap it into garbage.
    var connect: ((Int, Int) -> Attached?)?
    var onTitle: ((String) -> Void)?
    private var pending: DispatchWorkItem?
    private var painted: Palette?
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

    func send(source: TerminalView, data: ArraySlice<UInt8>) { conn?.send(data) }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        size = (newCols, newRows)
        if let conn { conn.resize(cols: newCols, rows: newRows) } else { attachSoon() }
    }
    func setTerminalTitle(source: TerminalView, title: String) { onTitle?(title) }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {}
    func bell(source: TerminalView) { NSSound.beep() }
    func clipboardCopy(source: TerminalView, content: Data) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(content, forType: .string)
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// Panes of one project that sit on top of each other. The columns stand side by side.
struct PaneColumn: Identifiable, Equatable {
    var id = UUID().uuidString
    var ids: [String]  // session ids, top to bottom
}

/// Live terminal sessions (owned by the daemon), the view cache, and which sessions each project shows in panes.
/// Terminal sessions are deliberately not in Store: the daemon is their source of truth.
@MainActor
final class Terminals: ObservableObject {
    @Published private(set) var sessions: [SessionInfo] = []
    /// Project UUID string -> the sessions shown as panes. No entry yet means "default to the first session".
    @Published private(set) var panes: [String: [PaneColumn]] = [:]
    /// Where a session goes in a project's panes: in the focused pane's place, to its right, or under it.
    enum Place { case here, right, below }
    @Published private(set) var focused: String?
    /// Bumped to force the pane for a session to rebuild its view (after a dropped connection).
    @Published private(set) var epoch: [String: Int] = [:]
    /// What the program in a session calls itself (Claude Code: the session's topic). Opened terminals only:
    /// it is ahead of the daemon's `topic`, which comes with the next poll.
    @Published private var titles: [String: String] = [:]
    /// Whether the title of an opened terminal says Claude works. Ahead of the daemon's `busy`, like `titles`.
    @Published private var spinning: [String: Bool] = [:]
    /// What Claude's hooks said last: it was given a prompt (working), asks (waiting), finished unseen (review)
    /// or finished and was looked at (done).
    @Published private var flags: [String: TerminalStatus] = [:]
    private var live: [String: LiveTerminal] = [:]
    private var started = false
    /// The daemon answered once: before that, every terminal would look gone.
    @Published private(set) var loaded = false
    /// Terminals Claude was seen running in since launch. One where it no longer runs has ended its session.
    private var claudeSeen: Set<String> = []
    /// Where Claude sessions are remembered (see Resume). Set by the window.
    weak var store: Store?

    /// Starts the daemon if needed, then polls the session list (titles change as programs start).
    func start() {
        guard !started else { return }
        started = true
        // Clicking inside a terminal focuses its pane (TerminalView's becomeFirstResponder is not open to override).
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            var v = e.window?.contentView?.hitTest(e.locationInWindow)
            while let cur = v, !(cur is TerminalView) { v = cur.superview }
            if let v, let id = self?.live.first(where: { $0.value.view === v })?.key {
                DispatchQueue.main.async { self?.focus(id) }
            }
            return e
        }
        // Typing into a terminal answers whatever Claude asked there.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if let self, !self.flags.isEmpty, let v = e.window?.firstResponder as? TerminalView,
               let id = self.live.first(where: { $0.value.view === v })?.key, self.flags[id] != nil {
                DispatchQueue.main.async { self.flags[id] = nil }
            }
            return e
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.seen() }
        }
        Task {
            _ = await Task.detached { DaemonClient.ensureRunning() }.value
            while true {
                await refresh()
                await pollPause(2)  // ponytail: polling, not pushed by the daemon
            }
        }
    }

    func sessions(of project: UUID) -> [SessionInfo] {
        sessions.filter { $0.project == project.uuidString }
    }

    /// The name shown for a session: a Claude session's topic once it has one, else the process name.
    func name(_ s: SessionInfo) -> String {
        s.title == "claude" ? titles[s.id] ?? s.topic ?? s.title : s.title
    }

    /// Waiting, review and done come from Claude's hooks and dialogs, working from its hooks and window title, the
    /// rest from the daemon.
    func status(_ s: SessionInfo) -> TerminalStatus {
        let flag = flags[s.id], claude = s.title == "claude"
        if s.asking == true || flag == .waiting { return .waiting }
        if claude, spinning[s.id] ?? s.busy == true { return .working }
        if let flag { return flag }  // also before the poll has seen Claude start
        return s.busy == true ? .running : .idle
    }

    /// The status that most wants the owner among a project's terminals.
    func status(of project: UUID) -> TerminalStatus {
        sessions(of: project).map(status).max() ?? .idle
    }

    /// Takes in a hook payload: Claude started, stopped, or asks something, in the terminal whose shell started it.
    func note(_ payload: [String: Any]) {
        guard let pids = payload[HookServer.pidsKey] as? [Int], let s = sessions.first(where: { pids.contains($0.pid) }) else { return }
        switch payload["hook_event_name"] as? String {
        case "UserPromptSubmit": flags[s.id] = .working  // until the title spins, or if it never does
        case "Notification": flags[s.id] = .waiting
        case "Stop": flags[s.id] = watching(s.id) ? .done : .review
        case "SessionStart":
            // Only the Claude the terminal runs, not one that Claude itself started (`claude -p` from a tool call).
            guard let session = payload["session_id"] as? String, UUID(uuidString: session) != nil,
                  let project = UUID(uuidString: s.project), let p = store?.projects.first(where: { $0.id == project }),
                  pids.prefix(while: { $0 != s.pid }).filter(Resume.isClaude).count <= 1 else { return }
            remember(session, in: s.id, project: p, cwd: payload["cwd"] as? String ?? s.cwd, command: p.claude, name: nil, task: nil)
            claudeSeen.insert(s.id)
        default: break
        }
    }

    private func remember(_ session: String, in terminal: String, project: Project, cwd: String, command: String, name: String?, task: UUID?) {
        guard let store, let i = store.projects.firstIndex(where: { $0.id == project.id }) else { return }
        store.projects[i].claudeSessions = Resume.record(store.projects[i].claudeSessions ?? [], session: session, terminal: terminal,
                                                         cwd: cwd, command: command, name: name, task: task)
    }

    /// Claude sessions of the project whose terminal is gone while Claude ran in it.
    func resumable(_ project: Project) -> [ClaudeSession] {
        loaded ? project.resumable(live: Set(sessions.map(\.id))) : []
    }

    /// Whether the session's terminal still runs it.
    func isOpen(_ c: ClaudeSession) -> Bool {
        c.running && sessions.contains { $0.id == c.terminal }
    }

    /// Shows the session's terminal if it still runs, else starts `claude --resume` for it in a new terminal, in
    /// the focused pane's place. Returns the terminal, nil if the daemon could not be reached.
    @discardableResult
    func resume(_ c: ClaudeSession, in project: Project) -> String? {
        if isOpen(c) { show(c.terminal, in: project.id); return c.terminal }
        guard let line = Resume.line(c) else { return nil }
        let id = UUID().uuidString
        let cwd = FileManager.default.fileExists(atPath: c.cwd) ? c.cwd : project.activePath
        _ = view(for: id, project: project.id, cwd: cwd, attachNow: true)
        guard let conn = live[id]?.conn else { live[id] = nil; return nil }
        conn.send(Array(line.utf8)[...])
        remember(c.id, in: id, project: project, cwd: c.cwd, command: c.command, name: c.name, task: c.task)
        put(id, .here, in: project.id)
        Task { try? await Task.sleep(for: .milliseconds(400)); await refresh() }
        return id
    }

    /// Drops a gone session from the resumable ones. It stays known to its task.
    func dismiss(_ c: ClaudeSession) {
        setRunning(false, terminals: [c.terminal], only: c.id)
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
            } else if first || claudeSeen.contains(s.id) {
                claudeSeen.remove(s.id)
                projects[p].claudeSessions![i].running = false
            }
        }
        if projects != store.projects { store.projects = projects }
    }

    /// The owner has the app in front with this terminal in a pane on screen.
    private func watching(_ id: String) -> Bool {
        guard NSApp?.isActive == true, UserDefaults.standard.string(forKey: "tab") == ProjectTab.sessions.rawValue,
              let project = sessions.first(where: { $0.id == id })?.project, let uuid = UUID(uuidString: project),
              UserDefaults.standard.string(forKey: "selectedProject") == project else { return false }
        return paneIDs(uuid).contains(id)
    }

    /// Finished work on screen counts as reviewed. A question stays until it is answered.
    func seen() {
        for (id, flag) in flags where flag == .review && watching(id) { flags[id] = .done }
    }

    /// Types dropped files into a terminal as a paste, and focuses it.
    func paste(files paths: [String], into id: String) {
        guard !paths.isEmpty, let view = live[id]?.view else { return }
        view.pasteText(paths.map { DropFiles.escape($0) + " " }.joined())
        focus(id)
        NSApp.activate(ignoringOtherApps: true)
    }

    func columns(_ project: UUID) -> [PaneColumn] {
        if let columns = panes[project.uuidString] { return columns }
        return sessions(of: project).first.map { [PaneColumn(id: "first", ids: [$0.id])] } ?? []
    }

    func paneIDs(_ project: UUID) -> [String] { columns(project).flatMap(\.ids) }

    /// The pane that has focus in a project: the focused session if it is shown there, else the first pane.
    func focusedPane(_ project: UUID) -> String? {
        let ids = paneIDs(project)
        return focused.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
    }

    func focus(_ id: String) {
        if focused != id { focused = id }
        seen()
    }

    /// Shows a session in the focused pane, or in a new pane on the right when `split`.
    func show(_ id: String, in project: UUID, split: Bool = false) {
        guard paneIDs(project).contains(id) else { return put(id, split ? .right : .here, in: project) }
        panes[project.uuidString] = columns(project)
        focus(id)
    }

    /// Puts a session into the project's panes, relative to the focused one, and focuses it.
    private func put(_ id: String, _ place: Place, in project: UUID) {
        var columns = columns(project)
        let at = focusedPane(project).flatMap { f in columns.indices.compactMap { c in columns[c].ids.firstIndex(of: f).map { (c, $0) } }.first }
        switch (place, at) {
        case (.here, let (c, r)?): columns[c].ids[r] = id
        case (.right, let (c, _)?): columns.insert(PaneColumn(ids: [id]), at: c + 1)
        case (.below, let (c, r)?): columns[c].ids.insert(id, at: r + 1)
        case (_, nil): columns.append(PaneColumn(ids: [id]))
        }
        panes[project.uuidString] = columns
        focus(id)
    }

    private func without(_ id: String, _ columns: [PaneColumn]) -> [PaneColumn] {
        columns.map { PaneColumn(id: $0.id, ids: $0.ids.filter { $0 != id }) }.filter { !$0.ids.isEmpty }
    }

    func hide(_ id: String, in project: UUID) {
        let columns = without(id, columns(project))
        panes[project.uuidString] = columns
        if focused == id { focused = columns.last?.ids.last }
    }

    /// New shell in the project's folder. By default it takes the focused pane's place, and the terminal that was
    /// there keeps running in the sidebar; `.right` and `.below` split the pane `from` (or the focused one) instead.
    func newTerminal(in project: UUID, _ place: Place = .here, from: String? = nil) {
        let id = UUID().uuidString
        if let from { focused = from }
        put(id, place, in: project)
        Task { try? await Task.sleep(for: .milliseconds(400)); await refresh() }
    }

    /// Starts Claude (the project's command for it) on a prompt in a new terminal in the project's folder. The terminal shows up in the
    /// sidebar; it becomes a pane when picked there. Returns nil if the daemon could not be reached.
    @discardableResult
    func startClaude(in project: Project, prompt: String, with: String = "", name: String? = nil, task: UUID? = nil) -> String? {
        let id = UUID().uuidString
        // The prompt goes through a file: typed straight into the shell, a long plan would overflow the
        // terminal's 1024-byte input line and any quote in it would need escaping.
        let dir = supportDir.appendingPathComponent("prompts", isDirectory: true)
        let file = dir.appendingPathComponent("\(id).txt")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let session = UUID()
        let launch = SendWith.launch(with, prompt: prompt, file: file.path, claude: project.claude, session: session)
        guard (try? launch.text.write(to: file, atomically: true, encoding: .utf8)) != nil else { return nil }
        _ = view(for: id, project: project.id, cwd: project.activePath, attachNow: true)  // attaching creates the session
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
        Task {
            await Task.detached { DaemonClient.kill(id) }.value
            await refresh()
        }
    }

    func killAll(in project: UUID) {
        for s in sessions(of: project) { kill(s.id) }
        panes[project.uuidString] = nil
    }

    /// The cached view for a session, attaching to the daemon (which creates the session if new) on first use.
    func view(for id: String, project: UUID, cwd: String, attachNow: Bool = false) -> TerminalView {
        if let l = live[id] { return l.view }
        let view = TerminalView(frame: .zero, font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular))
        // Drawn by the GPU: with the default renderer a Claude session that animates costs a third of a processor core.
        // Stays on the default where there is no usable GPU.
        if ProcessInfo.processInfo.environment["ARCHITECT_TERMINAL_CPU"] == nil { try? view.setUseMetal(true) }
        let l = LiveTerminal(view: view)
        l.paint(Theme.palette)
        view.terminalDelegate = l
        live[id] = l
        l.onTitle = { [weak self] title in
            let topic = Daemon.topic(of: title), working = Daemon.working(title)
            DispatchQueue.main.async {
                guard let self else { return }
                if let topic, self.titles[id] != topic { self.titles[id] = topic }
                if self.spinning[id] != working { self.spinning[id] = working }
                if working, self.flags[id] == .working { self.flags[id] = nil }  // the title says it from here on
            }
        }
        l.connect = { [weak self, weak view, weak l] cols, rows in
            Attached(id: id, project: project.uuidString, cwd: cwd, cols: cols, rows: rows, onData: { bytes in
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

    private func connectionClosed(_ id: String, _ l: LiveTerminal) {
        guard live[id] === l else { return }  // we closed it ourselves
        Task { await refresh(eof: id) }
    }

    func refresh(eof: String? = nil) async {
        guard let new = await Task.detached(operation: { DaemonClient.list() }).value else { return }
        let newIDs = Set(new.map(\.id))
        var gone = Set(sessions.map(\.id)).subtracting(newIDs)
        if let eof, !newIDs.contains(eof) { gone.insert(eof) }
        let wasClaude = Set(sessions.filter { $0.title == "claude" }.map(\.id))
        for s in new where wasClaude.contains(s.id) && s.title != "claude" { flags[s.id] = nil }  // Claude exited
        if new != sessions { sessions = new }
        for s in new where s.busy == true && flags[s.id] == .working { flags[s.id] = nil }
        track(new)
        if !loaded { loaded = true }
        for id in gone { forget(id) }
        if let eof, newIDs.contains(eof) {  // we were dropped but the session lives: re-attach with a fresh view
            live[eof] = nil
            epoch[eof, default: 0] += 1
        }
    }

    private func forget(_ id: String) {
        if let l = live.removeValue(forKey: id) { l.conn?.close() }
        titles[id] = nil
        spinning[id] = nil
        flags[id] = nil
        for (key, columns) in panes where columns.contains(where: { $0.ids.contains(id) }) { panes[key] = without(id, columns) }
        if focused == id { focused = nil }
    }
}
