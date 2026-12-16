import AppKit
import SwiftUI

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
    }

    // lazy: no web view (and no WebKit process) until the Code tab is first used
    lazy var editor: EditorWeb = {
        let e = EditorWeb()
        e.onDirty = { [weak self] path, on in
            guard let self, self.files[path] != nil else { return }  // nil: closed or renamed meanwhile
            if on { self.dirty.insert(path); return }
            self.dirty.remove(path)
            self.drafts[path] = nil
            // Edits undone during a conflict: nothing is left to protect, so the next refresh loads the disk's version.
            if self.conflicts.removeValue(forKey: path) != nil { self.dates[path] = nil }
        }
        e.onDraft = { [weak self] path, text in if self?.dirty.contains(path) == true { self?.drafts[path] = text } }
        e.onRestart = { [weak self] in self?.restore() }
        return e
    }()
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
    private var dates: [String: Date] = [:]
    private var drafts: [String: String] = [:]  // copies of the unsaved text
    private var saving: Set<String> = []
    private var shown: String?  // the file the editor should be showing
    private var launchFile = ProcessInfo.processInfo.environment["ARCHITECT_OPEN_FILE"]

    func state(_ root: String) -> State { states[root] ?? State() }

    /// Called when the tab appears: lists the root, shows the project's active file, honors ARCHITECT_OPEN_FILE once.
    func appear(_ root: String) {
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

    func open(_ path: String, in root: String) {
        var s = state(root)
        if !s.open.contains(path) { s.open.append(path) }
        states[root] = s
        if files[path] == nil { fetch(path) }
        reveal(path, in: root)
        activate(path, in: root)
    }

    /// ⌘N, as in VS Code: an empty tab named Untitled-1 with no file behind it. `dir` is where saving starts.
    func addUntitled(in dir: String, root: String) {
        let taken = Set(states.values.flatMap(\.open))
        let path = (1...).lazy.map { "\(dir)/Untitled-\($0)" }.first { !taken.contains($0) && !FileManager.default.fileExists(atPath: $0) }!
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
        Task {
            let r = await Task.detached { (CodeFiles.read(path), CodeFiles.modified(path)) }.value
            guard files[path] == nil, states.values.contains(where: { $0.open.contains(path) }) else { return }
            files[path] = r.0
            dates[path] = r.1
            if case .text(let t) = r.0 { _ = await editor.load(path, t) }
            if shown == path { await editor.show(path) }
        }
    }

    func activate(_ path: String, in root: String) {
        states[root, default: State()].active = path
        states[root]?.selected = path
        display(path)
        Task { await reload(path) }
    }

    private func display(_ path: String?) {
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
        if wasActive { s.active = s.open.isEmpty ? nil : s.open[min(i, s.open.count - 1)]; s.selected = s.active }
        states[root] = s
        if !states.values.contains(where: { $0.open.contains(path) }) {
            files[path] = nil
            dates[path] = nil
            drafts[path] = nil
            conflicts[path] = nil
            dirty.remove(path)
            untitled.remove(path)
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
        guard let root = states.first(where: { $0.value.open.contains(path) })?.key, !saving.contains(path), let url = askName(path) else { return nil }
        // The folder as the tree spells it (/tmp, not /private/tmp), so the file and its tab are one path.
        let dir = (path as NSString).deletingLastPathComponent
        let same = url.deletingLastPathComponent().resolvingSymlinksInPath() == URL(fileURLWithPath: dir).resolvingSymlinksInPath()
        let target = same ? dir + "/" + url.lastPathComponent : url.path
        if states.values.contains(where: { $0.open.contains(target) }) {
            problem = "\u{201C}\(url.lastPathComponent)\u{201D} is open in a tab. Close that tab first."
            return nil
        }
        saving.insert(path)
        guard let (text, version) = await editor.text(path) else { saving.remove(path); problem = "The editor did not answer."; return nil }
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
        return target
    }

    private func write(_ path: String, overwrite: Bool) async -> Bool {
        guard case .text(let base)? = files[path], saving.insert(path).inserted else { return false }
        defer { saving.remove(path) }
        guard let (text, version) = await editor.text(path) else { problem = "The editor did not answer."; return false }
        let result = await Task.detached { () -> (Saved, Loaded) in
            let r = CodeFiles.save(text, to: path, base: overwrite ? nil : base)
            return (r, r == .conflict ? CodeFiles.read(path) : .missing)
        }.value
        switch result.0 {
        case .saved(let date):
            files[path] = .text(text)
            dates[path] = date
            conflicts[path] = nil
            await editor.saved(path, version)  // what was typed since stays unsaved
            return true
        case .conflict:
            conflicts[path] = result.1
            return false
        case .failed(let why):
            problem = why
            return false
        }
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
        let r = await Task.detached { (CodeFiles.read(path), CodeFiles.modified(path)) }.value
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
            State(open: $0.open.map(moved), active: $0.active.map(moved), selected: $0.selected.map(moved), expanded: Set($0.expanded.map(moved)))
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
               discard: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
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
        guard entry.isDir else { return open(entry.path, in: root) }
        states[root, default: State()].selected = entry.path
        toggle(entry.path, in: root)
    }

    func toggle(_ dir: String, in root: String) {
        if state(root).expanded.contains(dir) {
            states[root, default: State()].expanded.remove(dir)
        } else {
            states[root, default: State()].expanded.insert(dir)
            Task { listings[dir] = await Task.detached { CodeFiles.list(dir) }.value }
        }
    }

    func collapseAll(_ root: String) { states[root]?.expanded = [] }

    /// Unfolds the folders above a file, so the tree can show where it is.
    private func reveal(_ path: String, in root: String) {
        var dir = (path as NSString).deletingLastPathComponent
        while dir.hasPrefix(root + "/") {
            if !state(root).expanded.contains(dir) { toggle(dir, in: root) }
            dir = (dir as NSString).deletingLastPathComponent
        }
    }

    /// Re-reads one file if its modification date changed, and gives the editor the new text. If the file has unsaved
    /// edits the editor refuses it, and the two versions are a conflict for the owner to settle.
    private func reload(_ path: String) async {
        let old = dates[path]
        guard files[path] != nil, !saving.contains(path), !untitled.contains(path) else { return }
        let new = await Task.detached { CodeFiles.modified(path) }.value
        guard new != old else { return }
        let r = await Task.detached { CodeFiles.read(path) }.value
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
        } else {
            files[path] = r
            await editor.close(path)
        }
        dates[path] = new
    }

    /// The ~3 s tick: active file, git marks, root and expanded folders.
    func refresh(_ root: String) async {
        if let a = state(root).active { await reload(a) }
        let dirs = [root] + state(root).expanded
        let (m, l) = await Task.detached { () -> (Marks, [String: [DirEntry]]) in
            (CodeFiles.marks(in: root), Dictionary(dirs.map { ($0, CodeFiles.list($0)) }, uniquingKeysWith: { a, _ in a }))
        }.value
        if marks[root] != m { marks[root] = m }
        for (d, entries) in l where listings[d] != entries { listings[d] = entries }
    }
}
