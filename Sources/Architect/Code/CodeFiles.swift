import SwiftUI

enum Mark: Equatable {
    case modified, added, untracked, deleted

    var letter: String {
        switch self { case .modified: "M"; case .added: "A"; case .untracked: "U"; case .deleted: "D" }
    }
    var color: Color {
        switch self {
        case .modified: Theme.accent
        case .added, .untracked: Theme.green
        case .deleted: Theme.error
        }
    }
}

/// Changed files of a project folder from `git status`, by path relative to that folder.
struct Marks: Equatable {
    var files: [String: Mark] = [:]
    var dirs: Set<String> = []  // every folder that contains a changed file
}

struct DirEntry: Equatable, Identifiable {
    let name: String
    let path: String
    let isDir: Bool
    var id: String { path }
}

/// What reading a file gave.
enum Loaded: Equatable {
    case text(String), tooLarge, binary, missing

    /// Byte for byte: String's own == calls differently composed accents equal, which on disk they are not.
    static func == (a: Loaded, b: Loaded) -> Bool {
        switch (a, b) {
        case (.text(let x), .text(let y)): x.utf8.elementsEqual(y.utf8)
        case (.tooLarge, .tooLarge), (.binary, .binary), (.missing, .missing): true
        default: false
        }
    }
}

/// What saving a file gave.
enum Saved: Equatable {
    case saved(Date?), conflict, failed(String)
}

/// Disk and git work for the code viewer. All blocking: call it off the main actor.
enum CodeFiles {
    /// The largest file opened without asking: `editor.maxFileSizeMB`, kept here by the Code model because this runs off the main actor.
    /// ponytail: a plain static written on the main actor and read anywhere; one stale read after a change is harmless.
    nonisolated(unsafe) static var maxBytes = 2_000_000

    /// Parses `git status --porcelain -z -uall`. `prefix` is the project folder's path inside the repository
    /// ("" at the top, "sub/" below it); changes outside it are dropped.
    static func parseStatus(_ out: String, prefix: String = "") -> Marks {
        var marks = Marks()
        var parts = out.split(separator: "\0", omittingEmptySubsequences: true).makeIterator()
        while let entry = parts.next() {
            guard entry.count > 3 else { continue }
            let x = entry[entry.startIndex], y = entry[entry.index(after: entry.startIndex)]
            var path = String(entry.dropFirst(3))
            if x == "R" || x == "C" || y == "R" || y == "C" { _ = parts.next() }  // the old name follows
            guard path.hasPrefix(prefix) else { continue }
            path.removeFirst(prefix.count)
            // ponytail: a rename or copy counts as modified; the old name is not shown as deleted.
            let mark: Mark = x == "?" ? .untracked : x == "D" || y == "D" ? .deleted : x == "A" ? .added : .modified
            marks.files[path] = mark
            var dir = (path as NSString).deletingLastPathComponent
            while !dir.isEmpty { marks.dirs.insert(dir); dir = (dir as NSString).deletingLastPathComponent }
        }
        return marks
    }

    static func marks(in root: String) -> Marks {
        let prefix = Git.run(["rev-parse", "--show-prefix"], in: root)
        guard prefix.ok else { return Marks() }  // not a repository
        return parseStatus(Git.raw(["status", "--porcelain", "-z", "-uall"], in: root).out, prefix: prefix.out)  // not `run`: " M file" starts with a space
    }

    /// Children of a folder: folders first, then files, each case-insensitively by name. Names in `hidden` are left out.
    static func list(_ dir: String, hidden: [String] = [".git"]) -> [DirEntry] {
        if let (far, there) = Far.at(dir) { return far.list(there, hidden: hidden) }
        let url = URL(fileURLWithPath: dir)
        let urls = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return urls.compactMap { u -> DirEntry? in
            guard !hidden.contains(u.lastPathComponent) else { return nil }
            let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            return DirEntry(name: u.lastPathComponent, path: u.path, isDir: isDir)
        }.sorted {
            $0.isDir != $1.isDir ? $0.isDir : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private static let bom = Data([0xEF, 0xBB, 0xBF])

    /// The text comes without its byte order mark; `save` puts it back.
    /// `force` reads a file over the size limit (the owner asked for that one file).
    static func read(_ path: String, force: Bool = false) -> Loaded {
        if let (far, there) = Far.at(path) { return far.read(there, max: force ? 60_000_000 : maxBytes) }
        let path = path.realPath  // the size and date of a link are its own, not the file's
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? Int else { return .missing }
        if size > maxBytes && !force { return .tooLarge }
        guard var data = FileManager.default.contents(atPath: path) else { return .missing }
        if data.starts(with: bom) { data = data.dropFirst(bom.count) }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { return .binary }
        return .text(text)
    }

    static func size(_ path: String) -> Int? {
        if let (far, there) = Far.at(path) { return far.stat([there])[0]?.size }
        return (try? FileManager.default.attributesOfItem(atPath: path.realPath)[.size]) as? Int
    }

    /// Nil when nothing is there.
    static func isFolder(_ path: String) -> Bool? {
        if let (far, there) = Far.at(path) { return far.stat([there])[0]?.isDir }
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &folder) ? folder.boolValue : nil
    }

    /// "1.4 MB", for the notice about a file over the limit.
    static func sizeText(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

    static func modified(_ path: String) -> Date? {
        if let (far, there) = Far.at(path) { return far.stat([there])[0]?.modified }
        return (try? FileManager.default.attributesOfItem(atPath: path.realPath)[.modificationDate]) as? Date
    }

    /// Writes an edited file. `base` is the text the edits started from: when the file no longer holds it, someone
    /// else (an agent, git) changed it since, and nothing is written. Without a base it overwrites.
    static func save(_ text: String, to path: String, base: String?) -> Saved {
        if let (far, there) = Far.at(path) { return far.save(text, to: there, base: base) }
        if let base, read(path) != .text(base) { return .conflict }
        let file = path.realPath, fm = FileManager.default
        // An atomic write replaces the file, which would get around its being read-only.
        if fm.fileExists(atPath: file), !fm.isWritableFile(atPath: file) { return .failed("You do not have permission to change this file.") }
        let marked = fm.contents(atPath: file)?.starts(with: bom) == true
        do { try ((marked ? bom : Data()) + Data(text.utf8)).write(to: URL(fileURLWithPath: file), options: .atomic) }
        catch { return .failed(error.localizedDescription) }
        return .saved(modified(path))
    }

    /// What is wrong with a typed path inside the project, or nil. It never leads out of it.
    static func problem(_ name: String) -> String? {
        let bad = name.split(separator: "/", omittingEmptySubsequences: false).contains { ["", ".", ".."].contains($0) }
        return bad ? "Type a name, such as notes.md or docs/notes.md." : nil
    }

    private static func taken(_ path: String) -> String { "\u{201C}\((path as NSString).lastPathComponent)\u{201D} already exists." }

    /// Makes an empty file or a folder, and the folders on the way there. Never replaces anything. Returns why it could not, or nil.
    static func create(_ path: String, folder: Bool) -> String? {
        if let (far, there) = Far.at(path) { return far.create(there, folder: folder) }
        let fm = FileManager.default
        if (try? fm.attributesOfItem(atPath: path)) != nil { return taken(path) }  // also a link that leads nowhere
        do {
            try fm.createDirectory(atPath: folder ? path : (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            if !folder { try Data().write(to: URL(fileURLWithPath: path), options: .withoutOverwriting) }
            return nil
        } catch { return error.localizedDescription }
    }

    /// Renames a file or folder. The file system itself refuses when the new name is taken, so nothing is ever replaced.
    static func rename(_ old: String, to new: String) -> String? {
        if let (far, there) = Far.at(old) { return far.rename(there, to: (new as NSString).lastPathComponent) }
        if renamex_np(old, new, UInt32(RENAME_EXCL)) == 0 { return nil }
        if errno == EEXIST { return taken(new) }
        guard errno == ENOTSUP else { return String(cString: strerror(errno)) + "." }
        // Some network and USB disks can't refuse by themselves.
        if (try? FileManager.default.attributesOfItem(atPath: new)) != nil { return taken(new) }
        return Darwin.rename(old, new) == 0 ? nil : String(cString: strerror(errno)) + "."
    }

    /// Moves a file or folder to the Trash, or to the Recycle Bin of the computer it is on.
    static func trash(_ url: URL) throws {
        if let (far, there) = Far.at(url.path) { try far.trash(there) } else { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
    }

    /// "12" or "12:5" (spaces allowed around the parts) as a line and a column, which is 1 when not given.
    /// Nil for anything else: no number, zero, negative, a third part.
    static func parseLocation(_ text: String) -> (line: Int, column: Int)? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard (1...2).contains(parts.count), let line = Int(parts[0]), line >= 1 else { return nil }
        guard parts.count == 2 else { return (line, 1) }
        guard let column = Int(parts[1]), column >= 1 else { return nil }
        return (line, column)
    }

    /// Files of the project, relative to `root`. Folders named in `hidden` are left out, and the scan of a plain folder
    /// also skips node_modules and .build for speed.
    static func candidates(in root: String, hidden: [String] = [".git"]) -> [String] {
        if let (far, there) = Far.at(root) { return far.files(in: there, hidden: hidden) }
        let git = Git.run(["ls-files", "--cached", "--others", "--exclude-standard"], in: root)
        if git.ok {
            return git.out.split(separator: "\n").map(String.init).filter { path in
                !path.split(separator: "/").dropLast().contains { hidden.contains(String($0)) } && FileManager.default.fileExists(atPath: root + "/" + path)
            }
        }
        let skip = Set(hidden + [".git", "node_modules", ".build"])
        var found: [String] = []
        let base = URL(fileURLWithPath: root)
        guard let walk = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        while let u = walk.nextObject() as? URL, found.count < 20_000 {
            if skip.contains(u.lastPathComponent) { walk.skipDescendants(); continue }
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true {
                found.append(u.pathComponents.suffix(walk.level).joined(separator: "/"))  // not by prefix: /tmp comes back as /private/tmp
            }
        }
        return found
    }

    /// Case-insensitive subsequence match over the path. File-name matches come before directory-only
    /// matches, then shorter paths before longer ones.
    static func rank(_ query: String, in paths: [String], limit: Int = 50) -> [String] {
        let q = Array(query.lowercased())
        func matches(_ s: String) -> Bool {
            var i = 0
            for c in s.lowercased() where i < q.count && c == q[i] { i += 1 }
            return i == q.count
        }
        let scored: [(path: String, tier: Int)] = paths.compactMap { p in
            if matches((p as NSString).lastPathComponent) { return (p, 0) }
            return matches(p) ? (p, 1) : nil
        }
        return scored.sorted { ($0.tier, $0.path.count, $0.path) < ($1.tier, $1.path.count, $1.path) }
            .prefix(limit).map(\.path)
    }
}
