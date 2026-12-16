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

/// Live terminal sessions (owned by the daemon), the view cache, and which sessions each project shows in panes.
/// Terminal sessions are deliberately not in Store: the daemon is their source of truth.
@MainActor
final class Terminals: ObservableObject {
    @Published private(set) var sessions: [SessionInfo] = []
    /// Project UUID string -> session ids shown as panes. No entry yet means "default to the first session".
    @Published private(set) var panes: [String: [String]] = [:]
    @Published private(set) var focused: String?
    /// Bumped to force the pane for a session to rebuild its view (after a dropped connection).
    @Published private(set) var epoch: [String: Int] = [:]
    /// What the program in a session calls itself (Claude Code: the session's topic).
    @Published private var titles: [String: String] = [:]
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
        Task {
            _ = await Task.detached { DaemonClient.ensureRunning() }.value
            while true {
                await refresh()
                try? await Task.sleep(for: .seconds(2))  // ponytail: polling, not pushed by the daemon
            }
        }
    }

    func sessions(of project: UUID) -> [SessionInfo] {
        sessions.filter { $0.project == project.uuidString }
    }

    /// The name shown for a session: a Claude session's topic once it has one, else the process name.
    func name(_ s: SessionInfo) -> String {
        s.title == "claude" ? titles[s.id] ?? s.title : s.title
    }

    /// Types dropped files into a terminal as a paste, and focuses it.
    func paste(files paths: [String], into id: String) {
        guard !paths.isEmpty, let view = live[id]?.view else { return }
        view.pasteText(paths.map { DropFiles.escape($0) + " " }.joined())
        focus(id)
        NSApp.activate(ignoringOtherApps: true)
    }

    func paneIDs(_ project: UUID) -> [String] {
        if let ids = panes[project.uuidString] { return ids }
        return sessions(of: project).first.map { [$0.id] } ?? []
    }

    /// The pane that has focus in a project: the focused session if it is shown there, else the first pane.
    func focusedPane(_ project: UUID) -> String? {
        let ids = paneIDs(project)
        return focused.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
    }

    func focus(_ id: String) { if focused != id { focused = id } }

    /// Shows a session in the focused pane, or in a new pane on the right when `split`.
    func show(_ id: String, in project: UUID, split: Bool = false) {
        var ids = paneIDs(project)
        if !ids.contains(id) {
            if !split, let i = focused.flatMap({ ids.firstIndex(of: $0) }) ?? ids.indices.last { ids[i] = id } else { ids.append(id) }
        }
        panes[project.uuidString] = ids
        focused = id
    }

    func hide(_ id: String, in project: UUID) {
        var ids = paneIDs(project)
        ids.removeAll { $0 == id }
        panes[project.uuidString] = ids
        if focused == id { focused = ids.last }
    }

    /// New shell in the project's folder, as a pane to the right of `after`.
    func newTerminal(in project: UUID, after: String?) {
        let id = UUID().uuidString
        var ids = paneIDs(project)
        ids.insert(id, at: after.flatMap { ids.firstIndex(of: $0) }.map { $0 + 1 } ?? ids.count)
        panes[project.uuidString] = ids
        focused = id
        Task { try? await Task.sleep(for: .milliseconds(400)); await refresh() }
    }

    /// Starts `claude` on a prompt in a new terminal in the project's folder. The terminal shows up in the
    /// sidebar; it becomes a pane when picked there. Returns nil if the daemon could not be reached.
    @discardableResult
    func startClaude(in project: Project, prompt: String) -> String? {
        let id = UUID().uuidString
        // The prompt goes through a file: typed straight into the shell, a long plan would overflow the
        // terminal's 1024-byte input line and any quote in it would need escaping.
        let dir = supportDir.appendingPathComponent("prompts", isDirectory: true)
        let file = dir.appendingPathComponent("\(id).txt")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard (try? prompt.write(to: file, atomically: true, encoding: .utf8)) != nil else { return nil }
        _ = view(for: id, project: project.id, cwd: project.activePath, attachNow: true)  // attaching creates the session
        guard let conn = live[id]?.conn else { live[id] = nil; return nil }
        let path = "'" + file.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        conn.send(Array("claude \"$(cat \(path); rm -f \(path))\"\n".utf8)[...])  // the file is gone before claude starts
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
        let l = LiveTerminal(view: view)
        l.paint(Theme.palette)
        view.terminalDelegate = l
        live[id] = l
        l.onTitle = { [weak self] title in
            // Claude Code animates a glyph in front of the topic; without it the title only changes with the topic.
            let topic = String(title.drop { !$0.isLetter && !$0.isNumber }).trimmingCharacters(in: .whitespaces)
            DispatchQueue.main.async {
                if let self, !topic.isEmpty, self.titles[id] != topic { self.titles[id] = topic }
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
        if let eof, newIDs.contains(eof) {  // we were dropped but the session lives: re-attach with a fresh view
            live[eof] = nil
            epoch[eof, default: 0] += 1
        }
    }

    private func forget(_ id: String) {
        if let l = live.removeValue(forKey: id) { l.conn?.close() }
        titles[id] = nil
        for key in panes.keys { panes[key]?.removeAll { $0 == id } }
        if focused == id { focused = nil }
    }
}
