import SwiftUI

/// What the Changes panel remembers: the list, the file whose diff is on screen, where in that diff the cursor is,
/// and the commit message. The list is refreshed by the Code tab's poll (`refresh`), and again after each action.
@MainActor
final class CodeChangesModel: ObservableObject {
    enum Base: String { case lastCommit, branchPoint }
    /// Which change of the diff is current, and which hunk of git's diff that is (nil when it has none).
    struct Position: Equatable { var index = 0, total = 0, hunk: Int? }
    enum HunkAction { case stage, unstage, revert }

    weak var code: CodeModel?
    @Published var open = false  // the panel stands in for the file tree
    @Published private(set) var base = Base.lastCommit
    @Published private(set) var list = ChangeList()
    @Published var picked: String?  // id of the highlighted row
    @Published private(set) var shown: Change?  // the file whose diff is in the editor area
    @Published private(set) var notice: String?  // binary, or too large: said instead of the diff
    @Published private(set) var at = Position()
    @Published var inline = false  // kept while the app runs
    @Published var message = ""
    @Published private(set) var problem: String?  // the last thing that failed, in git's words
    @Published private(set) var busy = false
    private(set) var root = ""
    private var hunks: (header: String, hunks: [DiffHunk]) = ("", [])
    private var baseCommit: String?
    @Published private(set) var baseName = ""  // the default branch, for the branch-point view
    private var pending: String?  // a path to open once the list has it (from the Overview)
    private var generation = 0  // a newer diff request makes older answers stale

    var readOnly: Bool { base == .branchPoint }

    /// Opens the panel with `path` (relative to the project folder) selected, if the list has it.
    func reveal(_ path: String) {
        pending = path
        showPanel()
    }

    /// The panel in place of the tree or the search.
    func showPanel() {
        code?.searching = false
        open = true
        UserDefaults.standard.set(true, forKey: "codeTree")
    }

    func setBase(_ b: Base) {
        guard b != base else { return }
        base = b
        list = ChangeList()
        leave()
        picked = nil
        problem = nil
        Task { await refresh(root) }
    }

    // MARK: list

    /// Reads the list again. Called from the Code tab's poll while the panel is open, so there is no timer of its own.
    func refresh(_ folder: String) async {
        if folder != root { root = folder; list = ChangeList(); leave(); picked = nil; problem = nil }
        let branch = base == .branchPoint
        guard let (new, point) = await Task.detached(operation: { Far.sure { (CodeChanges.load(in: folder, branchPoint: branch), branch ? Git.branchPoint(in: folder) : nil) } }).value else { return }
        guard folder == root, branch == (base == .branchPoint) else { return }
        baseCommit = point?.base
        baseName = point?.name ?? ""
        if new != list { list = new }
        await reconcile()
    }

    /// After a new list: opens the file the Overview asked for, and keeps the diff on screen true to the list.
    private func reconcile() async {
        if let p = pending {  // asked for once: a file that is not in the list is not waited for
            pending = nil
            if let c = list.all.first(where: { $0.path == p }) { return await show(c) }
        }
        if let id = picked, !list.all.contains(where: { $0.id == id }) { picked = nil }
        guard let s = shown else { return }
        if let now = list.all.first(where: { $0.id == s.id }) {
            if now != s { await show(now, keeping: at.index) }
        } else if let moved = list.all.first(where: { $0.path == s.path }) {  // staged or unstaged: it is in the other group now
            await show(moved, keeping: at.index)
        } else {
            leave()
        }
    }

    // MARK: the diff

    /// Puts the diff of a change in the editor area. Nothing is opened as a tab.
    func show(_ c: Change, keeping index: Int = 0) async {
        guard let code else { return }
        let folder = root, point = baseCommit
        picked = c.id
        shown = c
        notice = nil
        code.endCompare()
        generation += 1
        let mine = generation
        let (sides, found) = await Task.detached { (CodeChanges.sides(of: c, in: folder, base: point), CodeChanges.hunks(of: c, in: folder)) }.value
        guard mine == generation else { return }
        hunks = found
        at = Position()
        func text(_ l: Loaded) -> String? {
            switch l { case .text(let t): t; case .missing: ""; default: nil }
        }
        let why: String? = switch (sides.left, sides.right) {
        case (.binary, _), (_, .binary): "Binary file: there is no diff to show."
        case (.tooLarge, _), (_, .tooLarge): "Too large to show (over \(CodeFiles.maxBytes / 1_000_000) MB)."
        default: c.binary ? "Binary file: there is no diff to show." : nil
        }
        notice = why
        if why == nil, let l = text(sides.left), let r = text(sides.right) {
            await code.editor.compare(name: c.path, left: l, right: r, inline: inline, at: index)
        } else {
            await code.editor.endDiff()
        }
    }

    /// Takes the diff off the screen; the editor shows its own file again.
    func leave() {
        guard shown != nil else { return }
        shown = nil
        notice = nil
        at = Position()
        generation += 1
        Task { await code?.editor.endDiff() }
    }

    /// The editor says which change it is on: "index|count|origStart|origEnd|modStart|modEnd".
    func reached(_ report: String) {
        let n = report.split(separator: "|").compactMap { Int($0) }
        guard n.count == 6, shown != nil else { return }
        // The hunk of git's diff that holds that change, by where it is on the new side.
        let line = max(n[4], 1)
        let hunk = hunks.hunks.firstIndex { line >= $0.newStart && line <= $0.newStart + max($0.newCount, 1) }
        at = Position(index: n[0], total: n[1], hunk: hunk)
    }

    func setInline(_ on: Bool) {
        inline = on
        Task { await code?.editor.setInline(on) }
    }

    func step(_ by: Int) { Task { await code?.editor.step(by) } }

    /// Hunk actions exist for a changed (not new, deleted or renamed) file that is staged or unstaged.
    var hunkActions: [HunkAction] {
        guard let s = shown, s.letter == "M", s.oldPath == nil, at.hunk != nil, !readOnly else { return [] }
        return s.group == .staged ? [.unstage] : s.group == .unstaged ? [.stage, .revert] : []
    }

    /// A normal editor tab for the file, at its first change.
    func openInEditor() {
        guard let c = shown, let code, c.letter != "D" else { return }
        let line = hunks.hunks.first?.firstChange ?? 1
        let path = root + "/" + c.path
        code.open(path, in: root)  // shows the file, which ends the diff
        Task { await code.editor.reveal(path, line: line) }
    }

    // MARK: actions

    func stage(_ cs: [Change]) { act { folder in Git.stage(Self.paths(cs), in: folder) } }
    func unstage(_ cs: [Change]) { act { folder in Git.unstage(Self.paths(cs), in: folder) } }
    /// The same for a file picked in the editor rather than in the list; `paths` are relative to `folder`.
    func stage(paths: [String], in folder: String) { root = folder; act { Git.stage(paths, in: $0) } }
    func unstage(paths: [String], in folder: String) { root = folder; act { Git.unstage(paths, in: $0) } }

    /// The change is lost: ask first (the view does). An untracked file goes to the Trash instead.
    func discard(_ c: Change) {
        if c.group == .untracked {
            guard let code else { return }
            do { try code.trash(root + "/" + c.path, in: root) } catch { problem = error.localizedDescription }
            Task { await refresh(root) }
        } else {
            act { folder in Git.discard(c.path, in: folder) }
        }
    }

    /// Stage, unstage or revert the hunk the diff is on.
    func hunk(_ what: HunkAction) {
        guard shown != nil, let i = at.hunk, let patch = CodeChanges.patch(hunks, i) else { return }
        act { folder in
            switch what {
            case .stage: Git.apply(patch, cached: true, reverse: false, in: folder)
            case .unstage: Git.apply(patch, cached: true, reverse: true, in: folder)
            case .revert: Git.apply(patch, cached: false, reverse: true, in: folder)
            }
        }
    }

    /// Commits the staged files. With nothing staged, `confirmAll` is asked first and everything is staged.
    func commit(confirmAll: (Int) -> Bool) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !readOnly, !text.isEmpty, !busy else { return }
        var all: ChangeList?
        if list.staged.isEmpty {
            guard !list.all.isEmpty else { problem = "There is nothing to commit."; return }
            guard confirmAll(list.fileCount) else { return }
            all = list
        }
        busy = true
        let folder = root
        Task {
            let result = await Task.detached { CodeChanges.commit(text, staging: all, in: folder) }.value
            busy = false
            if let why = result { problem = why } else { problem = nil; message = "" }
            await refresh(folder)
            await code?.refresh(folder)
        }
    }

    nonisolated private static func paths(_ cs: [Change]) -> [String] { cs.flatMap { [$0.path] + ($0.oldPath.map { [$0] } ?? []) } }

    /// Runs a git change off the main actor, shows what went wrong, and reads the list again.
    private func act(_ work: @escaping @Sendable (String) -> String?) {
        guard !busy else { return }
        let folder = root
        busy = true
        Task {
            let why = await Task.detached { work(folder) }.value
            busy = false
            problem = why
            await refresh(folder)
            await code?.refresh(folder)  // the file marks and the gutter
        }
    }
}
