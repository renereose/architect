import AppKit
import Combine
import SwiftUI
import Observation

/// Everything the Code tab remembers, in memory only: per project folder the open files, the active one
/// and the expanded folders, plus file contents, folder listings and git marks. Owns the one Monaco web view.
///
/// Agents write to the same files. Neither side's text is ever dropped unasked: a file with unsaved edits is not
/// reloaded, a save does not go over a version its edits were not based on, and both cases end up in `conflicts`.
@MainActor
final class CodeModel: ObservableObject {
    struct State {
        var open: [String] = []  // absolute paths
        var active: String?
        var selected: String?  // the highlighted row of the tree: the active file, or a folder clicked since
        var expanded: Set<String> = []
        /// The tab a single click opened: shown in italics, and replaced by the next single click. An edit or a
        /// double click makes it a tab like any other.
        var preview: String?

        /// Puts a tab for `path` among the open ones. Returns the preview tab it replaces, which is still in
        /// `open` for the caller to close: a preview is never dirty, so closing it asks nothing.
        mutating func place(_ path: String, preview wanted: Bool) -> String? {
            if open.contains(path) {
                if !wanted && preview == path { preview = nil }  // opened for real, not just looked at
                return nil
            }
            if wanted, let old = preview, let i = open.firstIndex(of: old) {
                open.insert(path, at: i + 1)
                preview = path
                return old
            }
            open.append(path)
            if wanted { preview = path }
            return nil
        }

        /// Moves a tab to where `target` is.
        mutating func move(_ path: String, onto target: String) {
            guard let from = open.firstIndex(of: path), let to = open.firstIndex(of: target), from != to else { return }
            open.remove(at: from)
            open.insert(path, at: to)
        }
    }

    // lazy: no web view (and no WebKit process) until the Code tab is first used
    lazy var editor: EditorWeb = {
        let e = EditorWeb()
        e.onDirty = { [weak self] path, on in
            guard let self, self.files[path] != nil else { return }  // nil: closed or renamed meanwhile
            if on {
                self.dirty.insert(path)
                for root in self.states.keys where self.states[root]?.preview == path { self.states[root]?.preview = nil }
                return
            }
            self.dirty.remove(path)
            self.drafts[path] = nil
            // Edits undone during a conflict: nothing is left to protect, so the next refresh loads the disk's version.
            if self.conflicts.removeValue(forKey: path) != nil { self.dates[path] = nil }
        }
        e.onDraft = { [weak self] path, text in
            guard let self, self.dirty.contains(path) else { return }
            self.drafts[path] = text
            self.scheduleAutosave(path)
        }
        e.onRestart = { [weak self] in self?.changes.leave(); self?.restore(); self?.applyOptions() }
        e.onCompare = { [weak self] report in self?.changes.reached(report) }
        e.onBlur = { [weak self] in
            if let path = self?.shown { self?.autosave(path, whenMode: "onFocusChange") }
        }
        editorCreated = true
        Task { await e.options(EditorSettings(project: currentRoot).monaco) }
        return e
    }()
    /// The Changes panel. Its changes make this model announce one too, so the Code tab redraws.
    lazy var changes: CodeChangesModel = {
        let m = CodeChangesModel()
        m.code = self
        changesLink = m.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        return m
    }()
    private var changesLink: AnyCancellable?
    @Published private(set) var states: [String: State] = [:]  // keyed by the project's active folder
    @Published private(set) var marks: [String: Marks] = [:]
    @Published private(set) var listings: [String: [DirEntry]] = [:]  // keyed by folder path
    @Published private(set) var files: [String: Loaded] = [:]  // as last read or saved: what unsaved edits are based on
    @Published private(set) var dirty: Set<String> = []  // files with unsaved edits
    @Published private(set) var untitled: Set<String> = []  // tabs that are not a file yet: saving them asks for the name
    /// Asks where an untitled tab is to be saved, given its placeholder path. The self-test answers for itself.
    var askName: (String) -> URL? = { path in
        let panel = NSSavePanel()
        panel.directoryURL = URL(fileURLWithPath: (path as NSString).deletingLastPathComponent)
        panel.nameFieldStringValue = (path as NSString).lastPathComponent
        return panel.runModal() == .OK ? panel.url : nil  // the panel itself asks before replacing a file
    }
    @Published private(set) var conflicts: [String: Loaded] = [:]  // what is on disk, for files that also have unsaved edits
    @Published var problem: String?  // why a save failed
    @Published var quickOpen = false
    @Published var gotoLine = false  // the Go to Line prompt (⌃G)
    @Published var searching = false  // the search panel stands in for the file tree (⇧⌘F)
    @Published private(set) var searchFocus = 0  // counts the asks to put the cursor in the search field
    @Published private(set) var diffing: String?  // the file shown next to HEAD
    let search = CodeSearchModel()
    /// The project folder whose Code tab is on screen, nil when none is: the commands and their keys work only then.
    private(set) var currentRoot: String?
    /// Files over the size limit that the owner chose to open anyway.
    @Published private(set) var openAnyway: Set<String> = []
    private var editorCreated = false
    private var failedSaves: Set<String> = []  // their last save did not work: no autosave until one does
    private var autosaveTimers: [String: Task<Void, Never>] = [:]
    var keyMonitor: Any?
    private var dates: [String: Date] = [:]
    private var drafts: [String: String] = [:]  // copies of the unsaved text
    private var saving: Set<String> = []
    private var shown: String?  // the file the editor should be showing
    private var launchFile = ProcessInfo.processInfo.environment["ARCHITECT_OPEN_FILE"]

    func state(_ root: String) -> State { states[root] ?? State() }

    init() {
        registerCommands()
        observeSettings()
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { for path in self?.dirty ?? [] { self?.autosave(path, whenMode: "onFocusChange") } }
        }
    }

    /// The Code tab went off the screen.
    func leave() { currentRoot = nil }

    /// Sends the settings to the editor, and keeps the size limit current. Called when one changes and when the project does.
    func applyOptions() {
        CodeFiles.maxBytes = Preferences.shared[.editorMaxFileSizeMB, project: currentRoot] * 1_000_000
        guard editorCreated else { return }
        let o = EditorSettings(project: currentRoot).monaco
        Task { await editor.options(o) }
    }

    /// Watches every setting the editor takes, once, again after each change (an observation fires once).
    private func observeSettings() {
        withObservationTracking {
            _ = EditorSettings(project: currentRoot)
            _ = Preferences.shared[.editorMaxFileSizeMB, project: currentRoot]
        } onChange: { [weak self] in
            Task { @MainActor in self?.applyOptions(); self?.observeSettings() }
        }
    }

    /// Called when the tab appears: lists the root, shows the project's active file, honors ARCHITECT_OPEN_FILE once.
    func appear(_ root: String) {
        currentRoot = root
        installKeys()
        applyOptions()
        if let f = launchFile {
            launchFile = nil
            open(f.hasPrefix("/") ? f : root + "/" + f, in: root)
        } else if let a = state(root).active {
            activate(a, in: root)
        } else {
            display(nil)  // the editor is shared: no other project's file may stay in it
        }
        Task { await refresh(root) }
    }

    /// `preview`: a tab that the next preview replaces, for a look at a file (a single click in the tree).
    func open(_ path: String, in root: String, preview: Bool = false) {
        var s = state(root)
        let replaced = s.place(path, preview: preview)
        states[root] = s
        if let old = replaced { drop(old, in: root) }
        if files[path] == nil { fetch(path) }
        reveal(path, in: root)
        activate(path, in: root)
    }

    /// ⌘N, as in VS Code: an empty tab named Untitled-1 with no file behind it. `dir` is where saving starts.
    func addUntitled(in dir: String, root: String) {
        let taken = Set(states.values.flatMap(\.open))
        let path = (1...).lazy.map { "\(dir)/Untitled-\($0)" }.first { !taken.contains($0) && CodeFiles.isFolder($0) == nil }!
        untitled.insert(path)
        files[path] = .text("")
        states[root, default: State()].open.append(path)
        Task {
            _ = await editor.load(path, "")
            if shown == path { await editor.show(path) }
        }
        activate(path, in: root)
    }

    private func fetch(_ path: String) {
        let force = openAnyway.contains(path)
        Task {
            let found = await Task.detached { Far.sure { (CodeFiles.read(path, force: force), CodeFiles.modified(path)) } }.value
            guard let r = found else { try? await Task.sleep(for: .seconds(2)); if states.values.contains(where: { $0.open.contains(path) }) { fetch(path) }; return }
            guard files[path] == nil, states.values.contains(where: { $0.open.contains(path) }) else { return }
            files[path] = r.0
            dates[path] = r.1
            if case .text(let t) = r.0 { _ = await editor.load(path, t) }
            if shown == path { await editor.show(path) }
        }
    }

    /// Opens a file that is over the size limit, this one only.
    func openLarge(_ path: String) {
        openAnyway.insert(path)
        files[path] = nil
        fetch(path)
    }

    func activate(_ path: String, in root: String) {
        states[root, default: State()].active = path
        states[root]?.selected = path
        display(path)
        refreshGutter(path, in: root)
        Task { await reload(path, in: root) }
    }

    /// A double click on a tab or a file: it stays.
    func keep(_ path: String, in root: String) {
        if states[root]?.preview == path { states[root]?.preview = nil }
    }

    func moveTab(_ path: String, onto target: String, in root: String) { states[root]?.move(path, onto: target) }

    private func display(_ path: String?) {
        if let old = shown, old != path { autosave(old, whenMode: "onFocusChange") }
        changes.leave()  // a diff of the changes panel is not any file's tab
        if diffing != nil && diffing != path { diffing = nil }  // the page closes it by itself
        shown = path
        Task { if shown == path { await editor.show(path ?? "") } }
    }

    /// Closes a file's tab, asking first when that would lose unsaved edits.
    func close(_ path: String, in root: String) {
        let elsewhere = states.contains { $0.key != root && $0.value.open.contains(path) }  // another project folder may share it
        guard dirty.contains(path), !elsewhere else { return drop(path, in: root) }
        let alert = NSAlert()
        alert.messageText = "Save your changes to \((path as NSString).lastPathComponent)?"
        alert.informativeText = "They are lost if you close it without saving."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: Task { if let at = await written(path) { drop(at, in: root) } else { activate(path, in: root) } }
        case .alertThirdButtonReturn: drop(path, in: root)
        default: break
        }
    }

    private func drop(_ path: String, in root: String) {
        var s = state(root)
        guard let i = s.open.firstIndex(of: path) else { return }
        s.open.remove(at: i)
        let wasActive = s.active == path
        if s.preview == path { s.preview = nil }
        if diffing == path { diffing = nil }
        if wasActive { s.active = s.open.isEmpty ? nil : s.open[min(i, s.open.count - 1)]; s.selected = s.active }
        states[root] = s
        if !states.values.contains(where: { $0.open.contains(path) }) {
            files[path] = nil
            dates[path] = nil
            drafts[path] = nil
            conflicts[path] = nil
            dirty.remove(path)
            untitled.remove(path)
            openAnyway.remove(path)
            failedSaves.remove(path)
            autosaveTimers[path]?.cancel()
            Task { if files[path] == nil { await editor.close(path) } }
        }
        if wasActive { display(s.active) }
    }

    // MARK: saving

    /// Writes the editor's text to disk. False when it was not written: the file changed under the edits (then it is
    /// in `conflicts`, unless `overwrite`) or the write failed (then `problem` says why).
    @discardableResult
    func save(_ path: String, overwrite: Bool = false) async -> Bool { await written(path, overwrite: overwrite) != nil }

    /// Saves, and returns the path it was written to: an untitled tab gets its name here. Nil when nothing was written.
    private func written(_ path: String, overwrite: Bool = false) async -> String? {
        untitled.contains(path) ? await saveUntitled(path) : await write(path, overwrite: overwrite) ? path : nil
    }

    /// Asks for the name, writes the file, and carries the tab with its undo history over to that name.
    private func saveUntitled(_ path: String) async -> String? {
        guard let root = states.first(where: { $0.value.open.contains(path) })?.key, !saving.contains(path),
              let url = Far.at(path) == nil ? askName(path) : askPath(path, in: root) else { return nil }
        // The folder as the tree spells it (/tmp, not /private/tmp), so the file and its tab are one path.
        let dir = (path as NSString).deletingLastPathComponent
        let same = url.deletingLastPathComponent().resolvingSymlinksInPath() == URL(fileURLWithPath: dir).resolvingSymlinksInPath()
        let target = same ? dir + "/" + url.lastPathComponent : url.path
        if states.values.contains(where: { $0.open.contains(target) }) {
            problem = "\u{201C}\(url.lastPathComponent)\u{201D} is open in a tab. Close that tab first."
            return nil
        }
        saving.insert(path)
        guard let (text, version) = await tidied(path) else { saving.remove(path); problem = "The editor did not answer."; return nil }
        let result = await Task.detached { CodeFiles.save(text, to: target, base: nil) }.value
        saving.remove(path)
        guard case .saved(let date) = result else {
            if case .failed(let why) = result { problem = why }
            return nil
        }
        await editor.saved(path, version)  // what was typed since stays unsaved
        untitled.remove(path)
        if let why = rename(path, to: target, in: root, onDisk: false) { problem = why; return nil }
        files[target] = .text(text)
        dates[target] = date
        NotificationCenter.default.post(name: PanelWeb.fileSaved, object: nil, userInfo: ["path": target])
        return target
    }

    private func write(_ path: String, overwrite: Bool) async -> Bool {
        guard case .text(let base)? = files[path], saving.insert(path).inserted else { return false }
        defer { saving.remove(path) }
        guard let (text, version) = await tidied(path) else { problem = "The editor did not answer."; return false }
        let result = await Task.detached { () -> (Saved, Loaded) in
            let r = CodeFiles.save(text, to: path, base: overwrite ? nil : base)
            return (r, r == .conflict ? CodeFiles.read(path) : .missing)
        }.value
        switch result.0 {
        case .saved(let date):
            NotificationCenter.default.post(name: PanelWeb.fileSaved, object: nil, userInfo: ["path": path])
            files[path] = .text(text)
            dates[path] = date
            conflicts[path] = nil
            failedSaves.remove(path)
            await editor.saved(path, version)  // what was typed since stays unsaved
            if let root = states.first(where: { $0.value.open.contains(path) })?.key { refreshGutter(path, in: root) }
            return true
        case .conflict:
            conflicts[path] = result.1
            return false
        case .failed(let why):
            problem = why
            failedSaves.insert(path)
            return false
        }
    }

    /// The editor's text and version, after the save settings (trailing spaces, final newline) were applied to it.
    private func tidied(_ path: String) async -> (String, Int)? {
        guard let first = await editor.text(path) else { return nil }
        let root = states.first { $0.value.open.contains(path) }?.key, p = Preferences.shared
        let edits = Tidy.edits(first.text, trim: p[.editorTrimTrailingWhitespace, project: root], newline: p[.editorInsertFinalNewline, project: root])
        guard !edits.isEmpty else { return first }
        await editor.tidy(path, edits)
        return await editor.text(path).map { ($0.text, $0.version) }
    }

    // MARK: autosave

    private func autosaveMode(_ path: String) -> String {
        Preferences.shared[.editorAutosave, project: states.first { $0.value.open.contains(path) }?.key]
    }

    /// After each edit, in the "after a pause" mode. The editor reports an edit 0.4 s after it, which counts toward the pause.
    private func scheduleAutosave(_ path: String) {
        autosaveTimers[path]?.cancel()
        guard autosaveMode(path) == "afterDelay" else { return }
        let ms = max(Preferences.shared[.editorAutosaveDelay, project: currentRoot] - 400, 0)
        autosaveTimers[path] = Task {
            try? await Task.sleep(for: .milliseconds(ms))
            if !Task.isCancelled { autosave(path, whenMode: "afterDelay") }
        }
    }

    /// Saves a file when its settings say so for this moment. A failure shows the same message as a manual save, once:
    /// the file is not tried again until a save works.
    func autosave(_ path: String, whenMode mode: String) {
        guard autosaveMode(path) == mode,
              Autosave.allows(mode: mode, path: path, dirty: dirty.contains(path), untitled: untitled.contains(path),
                              conflict: conflicts[path] != nil, failed: failedSaves.contains(path)) else { return }
        Task { await save(path) }
    }

    func saveAll() async -> Bool {
        var ok = true
        for path in dirty.sorted() where !(await save(path)) { ok = false }
        return ok
    }

    /// After a save of everything that left files behind: conflicts have their bar only in their own tab.
    func reportUnsaved() {
        let left = dirty.subtracting(untitled)  // an untitled one is left because its owner cancelled the question
        guard problem == nil, !left.isEmpty else { return }
        problem = "Not saved, because they changed on disk meanwhile: " + left.map(\.abbreviatingHome).sorted().joined(separator: ", ")
            + ". Open each in the Code tab to pick a version."
    }

    /// Settles a conflict with the text on disk. ⌘Z in the editor brings the edits back.
    func takeDisk(_ path: String) async {
        let force = openAnyway.contains(path)
        guard let r = await Task.detached(operation: { Far.sure { (CodeFiles.read(path, force: force), CodeFiles.modified(path)) } }).value else { return problem = "The computer can't be reached." }
        files[path] = r.0
        dates[path] = r.1
        conflicts[path] = nil
        if case .text(let t) = r.0 {
            await editor.revert(path, t)
        } else {  // deleted, or no longer text
            await editor.close(path)
            dirty.remove(path)
            drafts[path] = nil
        }
    }

    /// Fills a restarted editor again, unsaved text included.
    private func restore() {
        let unsaved = drafts
        Task {
            for (path, file) in files {
                guard case .text(let t) = file else { continue }
                _ = await editor.load(path, t)
                if let draft = unsaved[path] { await editor.edit(path, draft) }
            }
            if let shown { await editor.show(shown) }
        }
    }

    // MARK: creating, renaming, deleting (the questions are in CodeFileActions)

    /// Creates an empty file and opens it, or a folder. `name` is a path inside the project. Returns why it could not, or nil.
    func create(_ name: String, folder: Bool, in root: String) -> String? {
        let path = root + "/" + name
        if let why = CodeFiles.problem(name) ?? CodeFiles.create(path, folder: folder) { return why }
        if folder {
            reveal(path, in: root)
            states[root, default: State()].selected = path
        } else {
            open(path, in: root)
        }
        Task { await refresh(root) }
        return nil
    }

    /// Renames a file or folder on disk and takes along what is open in it: tabs, unsaved edits and their undo history.
    /// Not `onDisk` for an untitled tab that was just written under its name.
    func rename(_ old: String, to new: String, in root: String, onDisk: Bool = true) -> String? {
        func moved(_ p: String) -> String { p == old ? new : p.hasPrefix(old + "/") ? new + p.dropFirst(old.count) : p }
        guard new != old else { return nil }
        let open = Set(states.values.flatMap(\.open)), moving = open.filter { moved($0) != $0 }
        if !saving.isDisjoint(with: moving) { return "It is being saved right now. Try again." }
        if let tab = moving.map(moved).first(where: open.contains) {  // of a file that was deleted on disk
            return "A tab for \u{201C}\((tab as NSString).lastPathComponent)\u{201D} is still open. Close it first."
        }
        if onDisk, let why = CodeFiles.rename(old, to: new) { return why }
        func move<V>(_ d: inout [String: V]) { d = Dictionary(d.map { (moved($0.key), $0.value) }, uniquingKeysWith: { a, _ in a }) }
        let loaded = moving.filter { files[$0] != nil }
        move(&files); move(&dates); move(&drafts); move(&conflicts); move(&listings)
        dirty = Set(dirty.map(moved))
        shown = shown.map(moved)
        states = states.mapValues {
            State(open: $0.open.map(moved), active: $0.active.map(moved), selected: $0.selected.map(moved), expanded: Set($0.expanded.map(moved)),
                  preview: $0.preview.map(moved))
        }
        Task {
            for path in loaded { await editor.rename(path, to: moved(path)) }
            if let shown { await editor.show(shown) }
            await refresh(root)
        }
        for path in moving.subtracting(loaded) { fetch(moved(path)) }  // was still being read under its old name
        return nil
    }

    /// Files with unsaved edits at a path: the file itself, or those inside the folder.
    func unsaved(at path: String) -> Int { dirty.filter { $0 == path || $0.hasPrefix(path + "/") }.count }

    /// Moves a file or folder to the Trash and closes its tabs, unsaved or not. The self-test passes its own `discard`.
    func trash(_ path: String, in root: String,
               discard: (URL) throws -> Void = { try CodeFiles.trash($0) }) throws {
        func inside(_ p: String) -> Bool { p == path || p.hasPrefix(path + "/") }
        if saving.contains(where: inside) { throw CocoaError(.fileWriteUnknown) }  // the save would bring it back
        try discard(URL(fileURLWithPath: path))
        for (key, s) in states {
            for p in s.open where inside(p) { drop(p, in: key) }
            states[key]?.expanded = s.expanded.filter { !inside($0) }
            if let now = states[key]?.selected, inside(now) { states[key]?.selected = states[key]?.active }
        }
        Task { await refresh(root) }
    }

    // MARK: folders

    /// A click on a row of the tree.
    func pick(_ entry: DirEntry, in root: String) {
        guard entry.isDir else { return open(entry.path, in: root, preview: true) }
        states[root, default: State()].selected = entry.path
        toggle(entry.path, in: root)
    }

    func toggle(_ dir: String, in root: String) {
        if state(root).expanded.contains(dir) {
            states[root, default: State()].expanded.remove(dir)
        } else {
            states[root, default: State()].expanded.insert(dir)
            let hidden = Preferences.shared[.editorHiddenFolders, project: root]
            Task { listings[dir] = await Task.detached { CodeFiles.list(dir, hidden: hidden) }.value }
        }
    }

    /// Marks a tree row as selected without opening it (the arrow keys in the tree).
    func select(_ path: String, in root: String) { states[root, default: State()].selected = path }

    /// Unfolds the tree down to a file or folder and selects it (a click in the breadcrumb).
    func revealInTree(_ path: String, in root: String) {
        reveal(path, in: root)
        if CodeFiles.isFolder(path) == true, !state(root).expanded.contains(path) { toggle(path, in: root) }
        states[root, default: State()].selected = path
        searching = false
        changes.open = false
        UserDefaults.standard.set(true, forKey: "codeTree")
    }

    func collapseAll(_ root: String) { states[root]?.expanded = [] }

    /// Unfolds the folders above a file, so the tree can show where it is.
    func reveal(_ path: String, in root: String) {
        var dir = (path as NSString).deletingLastPathComponent
        while dir.hasPrefix(root + "/") {
            if !state(root).expanded.contains(dir) { toggle(dir, in: root) }
            dir = (dir as NSString).deletingLastPathComponent
        }
    }

    /// Re-reads one file if its modification date changed, and gives the editor the new text. If the file has unsaved
    /// edits the editor refuses it, and the two versions are a conflict for the owner to settle.
    private func reload(_ path: String, in root: String) async {
        let old = dates[path]
        guard files[path] != nil, !saving.contains(path), !untitled.contains(path) else { return }
        guard let new = await Task.detached(operation: { Far.sure { CodeFiles.modified(path) } }).value, new != old else { return }
        let force = openAnyway.contains(path)
        guard let r = await Task.detached(operation: { Far.sure { CodeFiles.read(path, force: force) } }).value else { return }
        guard let base = files[path], dates[path] == old, !saving.contains(path) else { return }  // closed or saved meanwhile
        if r == base {
            conflicts[path] = nil
        } else if dirty.contains(path) {
            conflicts[path] = r
        } else if case .text(let t) = r {
            guard await editor.load(path, t) else { conflicts[path] = r; dates[path] = new; return }
            guard files[path] != nil else { return }  // closed or renamed meanwhile
            files[path] = r
            if shown == path { await editor.show(path) }  // it had no model if it was missing or binary before
            refreshGutter(path, in: root)
        } else {
            files[path] = r
            await editor.close(path)
        }
        dates[path] = new
    }

    /// The ~3 s tick: active file, git marks, root and expanded folders.
    func refresh(_ root: String) async {
        if let a = state(root).active { await reload(a, in: root) }
        let dirs = [root] + state(root).expanded, hidden = Preferences.shared[.editorHiddenFolders, project: root]
        guard let (m, l) = await Task.detached(operation: { () -> (Marks, [String: [DirEntry]])? in
            Far.sure { (CodeFiles.marks(in: root), Dictionary(dirs.map { ($0, CodeFiles.list($0, hidden: hidden)) }, uniquingKeysWith: { a, _ in a })) }
        }).value else { return }
        if marks[root] != m {
            // The file's status changed under the editor (a commit, a checkout, an agent): its gutter marks are stale.
            if let a = state(root).active, marks[root]?.files[relativePath(a, in: root)] != m.files[relativePath(a, in: root)] { refreshGutter(a, in: root) }
            marks[root] = m
        }
        for (d, entries) in l where listings[d] != entries { listings[d] = entries }
    }

    // MARK: search, go to line, git

    /// ⇧⌘F: the search panel in place of the tree, with the cursor in the query field.
    func showSearch() {
        searching = true
        changes.open = false
        searchFocus += 1
        UserDefaults.standard.set(true, forKey: "codeTree")
    }

    /// Opens a search hit with the match selected. A click only previews the file, Return keeps it.
    func open(_ hit: SearchHit, match: NSRange, in root: String, preview: Bool) {
        let path = root + "/" + hit.path
        open(path, in: root, preview: preview)
        Task { await editor.reveal(path, line: hit.line, column: match.location + 1, length: match.length) }
    }

    /// Moves the cursor in the file that is shown. False when `text` is not `line` or `line:column`.
    @discardableResult
    func goTo(_ text: String) -> Bool {
        guard let at = CodeFiles.parseLocation(text), let shown else { return false }
        Task { await editor.reveal(shown, line: at.line, column: at.column) }
        return true
    }

    /// Draws the file's changes against HEAD in the gutter. Nothing for a file that git does not know.
    func refreshGutter(_ path: String, in root: String) {
        guard !untitled.contains(path) else { return }
        Task {
            let hunks = await Task.detached { Git.hunks(of: path, in: root) }.value
            await editor.gutter(path, hunks)
        }
    }

    /// Shows the file next to its text in HEAD. Returns why it could not, or nil.
    func compareWithHead(_ path: String, in root: String) async -> String? {
        let head = await Task.detached { Git.headText(of: path, in: root) }.value
        guard let head else { return "HEAD has no version of this file." }
        guard shown == path, await editor.diff(path, head: head) else { return "The file is not shown." }
        diffing = path
        return nil
    }

    func endCompare() {
        diffing = nil
        Task { await editor.endDiff() }
    }

    /// Puts the file back as HEAD has it. Unsaved edits are dropped too (⌘Z in the editor brings them back).
    func revertToHead(_ path: String, in root: String) async -> String? {
        let failed = await Task.detached { Git.revert(path, in: root) }.value
        if let failed { return failed }
        endCompare()
        await takeDisk(path)
        await refresh(root)
        refreshGutter(path, in: root)
        return nil
    }
}
