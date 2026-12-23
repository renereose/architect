import Foundation

/// Search across the files of a project (⇧⌘F): the runner and the parsers of what `git grep` and `grep` print.
/// The runner blocks, so it is called off the main actor; the parsers are pure.
struct SearchHit: Equatable, Identifiable {
    let path: String  // relative to the project folder
    let line: Int
    let text: String
    var id: String { "\(path):\(line)" }
}

struct SearchResult: Equatable {
    var hits: [SearchHit] = []
    var capped = false
    var error: String?
}

/// A running search that can be stopped from another thread.
final class GrepJob: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var stopped = false

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        stopped = true
        process?.terminate()
    }

    fileprivate func start(_ p: Process) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !stopped, (try? p.run()) != nil else { return false }
        process = p
        return true
    }
}

enum CodeSearch {
    static let cap = 2_000

    /// Parses the output with names ended by NUL: `git grep -n -z` prints `path NUL line NUL text`, BSD `grep --null`
    /// prints `path NUL line:text`. A path with a space or a colon survives because nothing is split on them.
    static func parse(_ out: String) -> [SearchHit] {
        out.split(separator: "\n", omittingEmptySubsequences: true).compactMap { row in
            guard let nul = row.firstIndex(of: "\0") else { return nil }
            var path = String(row[..<nul])
            if path.hasPrefix("./") { path.removeFirst(2) }
            let rest = row[row.index(after: nul)...]
            guard let end = rest.firstIndex(where: { $0 == "\0" || $0 == ":" }), let line = Int(rest[..<end]) else { return nil }
            return SearchHit(path: path, line: line, text: String(rest[rest.index(after: end)...]))
        }
    }

    /// Hits grouped by file, files and lines in the order they came.
    static func grouped(_ hits: [SearchHit]) -> [(path: String, hits: [SearchHit])] {
        var order: [String] = [], by: [String: [SearchHit]] = [:]
        for h in hits {
            if by[h.path] == nil { order.append(h.path) }
            by[h.path, default: []].append(h)
        }
        return order.map { ($0, by[$0]!) }
    }

    /// Where the query matches in a line, as UTF-16 ranges (what Monaco counts columns in).
    static func matches(_ query: String, in line: String, caseSensitive: Bool, regex: Bool) -> [NSRange] {
        guard !query.isEmpty,
              let re = try? NSRegularExpression(pattern: regex ? query : NSRegularExpression.escapedPattern(for: query),
                                                options: caseSensitive ? [] : [.caseInsensitive]) else { return [] }
        return re.matches(in: line, range: NSRange(line.startIndex..., in: line)).map(\.range).filter { $0.length > 0 }
    }

    /// Runs the search. A repository is searched with `git grep` (tracked and untracked files, `.gitignore` respected),
    /// anything else with `grep -r`. Stops reading at `cap` lines.
    static func run(_ query: String, in root: String, caseSensitive: Bool, regex: Bool, job: GrepJob) -> SearchResult {
        if let (far, there) = Far.at(root) { return far.search(query, in: there, caseSensitive: caseSensitive, regex: regex) }  // a newer one there ends the older
        let repo = Git.run(["rev-parse", "--git-dir"], in: root).ok
        var args = repo ? ["-C", root, "grep", "-n", "-I", "-z", "--untracked"]
                        : ["-rnI", "--null", "--exclude-dir=.git", "--exclude-dir=node_modules", "--exclude-dir=.build"]
        if !caseSensitive { args.append("-i") }
        args.append(regex ? "-E" : "-F")
        args += ["-e", query]
        if !repo { args.append(".") }
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: repo ? "/usr/bin/git" : "/usr/bin/grep")
        p.arguments = args
        if !repo { p.currentDirectoryURL = URL(fileURLWithPath: root) }
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        guard job.start(p) else { return SearchResult(error: "The search could not be started.") }
        var data = Data(), newlines = 0, capped = false
        let reader = out.fileHandleForReading
        while let chunk = try? reader.read(upToCount: 1 << 16), !chunk.isEmpty {
            data += chunk
            newlines += chunk.reduce(0) { $0 + ($1 == 10 ? 1 : 0) }
            if newlines >= cap { capped = true; p.terminate(); break }
        }
        // ponytail: stderr is read after stdout; a search that prints more than 64 KB of warnings first would stall.
        let why = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        p.waitUntilExit()
        var text = String(decoding: data, as: UTF8.self)
        if capped, let last = text.lastIndex(of: "\n") { text = String(text[...last]) }
        var hits = parse(text)
        if hits.count > cap { hits = Array(hits.prefix(cap)); capped = true }
        // Exit 1 is "no match"; anything else with nothing found is a bad pattern.
        let bad = !capped && hits.isEmpty && p.terminationStatus > 1
        return SearchResult(hits: hits, capped: capped, error: bad ? why.replacingOccurrences(of: "fatal: ", with: "") : nil)
    }
}
