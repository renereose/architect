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
    /// A key typed (or a path dropped) into the terminal. Not for escape sequences: arrow keys, and the mouse and
    /// focus reports a full-screen program asks for, are no answer to a question.
    var onInput: (() -> Void)?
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

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        conn?.send(data)
        if data.first != 0x1B { onInput?() }
    }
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
    /// What Claude Code does in each session, from its hooks. Kept here only: after a restart of the app a status
    /// comes back with the next event.
    @Published private(set) var work: [String: WorkState] = [:]
    private var live: [String: LiveTerminal] = [:]
    private var started = false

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
        // Hook events come from Store, which receives them; coming back to the app is looking at what is on screen.
        NotificationCenter.default.addObserver(forName: HookServer.received, object: nil, queue: .main) { [weak self] n in
            let payload = n.userInfo as? [String: Any] ?? [:]
            MainActor.assumeIsolated { self?.hook(payload) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.work.keys.filter { self?.inView($0) == true }.forEach { self?.seen($0) } }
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

    /// One hook event. It counts only with the id of the terminal it came from, which the daemon puts in every
    /// terminal's environment and the hook command sends along: Claude sessions in one folder are told apart by it.
    func hook(_ payload: [String: Any]) {
        guard let id = payload["architect_terminal"] as? String, !id.isEmpty, var next = WorkState.after(payload, work[id]) else { return }
        if !next.seen, inView(id) { next.seen = true }
        if work[id] != next { work[id] = next }
    }

    /// The owner typed into a terminal that waited for an answer: that was the answer, and Claude carries on.
    func typed(_ id: String) {
        if work[id]?.status == .needsInput { work[id] = WorkState(status: .working) }
    }

    /// The terminal was in view: a finished turn is no longer new, an exited Claude is forgotten.
    func seen(_ id: String) {
        guard var w = work[id], !w.seen else { return }
        w.seen = true
        work[id] = w.status == .exited ? nil : w
    }

    func mark(_ id: String) -> WorkMark? { work[id]?.mark }

    /// For a folded project: the most urgent mark among its terminals, and how many wait for an answer.
    func rollUp(_ project: UUID) -> (mark: WorkMark, needsInput: Int)? {
        WorkMark.rollUp(sessions(of: project).compactMap { mark($0.id) })
    }

    /// Shown as a pane of the project on screen, on its Sessions tab, while the app is in front.
    private func inView(_ id: String) -> Bool {
        guard NSApp?.isActive == true, UserDefaults.standard.string(forKey: "tab") == ProjectTab.sessions.rawValue,
              let project = UserDefaults.standard.string(forKey: "selectedProject").flatMap(UUID.init(uuidString:)) else { return false }
        return paneIDs(project).contains(id)
    }

    /// What the daemon names a session whose shell is in front again (see Daemon.Session.title).
    private static let shells: Set<String> = ["zsh", "bash", "fish", "sh", "dash", "ksh", "tcsh", "nu",
                                              URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "zsh").lastPathComponent]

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

    func focus(_ id: String) { if focused != id { focused = id } }

    /// Shows a session in the focused pane, or in a new pane on the right when `split`.
    func show(_ id: String, in project: UUID, split: Bool = false) {
        guard paneIDs(project).contains(id) else { return put(id, split ? .right : .here, in: project) }
        panes[project.uuidString] = columns(project)
        focused = id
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
        focused = id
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

    /// Starts `claude` on a prompt in a new terminal in the project's folder. The terminal shows up in the
    /// sidebar; it becomes a pane when picked there. Returns nil if the daemon could not be reached.
    @discardableResult
    func startClaude(in project: Project, prompt: String, with: String = "") -> String? {
        let id = UUID().uuidString
        // The prompt goes through a file: typed straight into the shell, a long plan would overflow the
        // terminal's 1024-byte input line and any quote in it would need escaping.
        let dir = supportDir.appendingPathComponent("prompts", isDirectory: true)
        let file = dir.appendingPathComponent("\(id).txt")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let launch = SendWith.launch(with, prompt: prompt, file: file.path)
        guard (try? launch.text.write(to: file, atomically: true, encoding: .utf8)) != nil else { return nil }
        _ = view(for: id, project: project.id, cwd: project.activePath, attachNow: true)  // attaching creates the session
        guard let conn = live[id]?.conn else { live[id] = nil; return nil }
        conn.send(Array(launch.line.utf8)[...])  // the file is gone before claude starts
        Task { try? await Task.sleep(for: .milliseconds(400)); await refresh() }
        return id
    }

    func kill(_ id: String) {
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
        l.onInput = { [weak self] in self?.typed(id) }
        l.onTitle = { [weak self] title in
            guard let topic = Daemon.topic(of: title) else { return }
            DispatchQueue.main.async {
                if let self, self.titles[id] != topic { self.titles[id] = topic }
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

    private func refresh(eof: String? = nil) async {
        guard let new = await Task.detached(operation: { DaemonClient.list() }).value else { return }
        let newIDs = Set(new.map(\.id))
        var gone = Set(sessions.map(\.id)).subtracting(newIDs)
        if let eof, !newIDs.contains(eof) { gone.insert(eof) }
        if new != sessions { sessions = new }
        for id in gone { forget(id) }
        // Claude Code has no hook that is sure to run when it ends (a crash, a kill), so the shell in front again
        // says it. Not for a few seconds after an event: this list may be older than the Claude that sent it.
        for s in new where Self.shells.contains(s.title) {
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
        if let l = live.removeValue(forKey: id) { l.conn?.close() }
        titles[id] = nil
        work[id] = nil
        for (key, columns) in panes where columns.contains(where: { $0.ids.contains(id) }) { panes[key] = without(id, columns) }
        if focused == id { focused = nil }
    }
}
