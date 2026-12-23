import Foundation

/// What a ⌘-click on a link in a terminal opens. SwiftTerm finds the text under the pointer (web addresses, and paths
/// like src/a.swift:12:3, also with spaces); this decides what that text is. The text is the program's output, so it
/// is not trusted: only known schemes count as addresses, and a path must exist.
enum TerminalLink: Equatable {
    /// Opened through SwiftTerm's own check, which asks before any scheme other than the web's.
    case web(String)
    case file(String, line: Int?, column: Int?)
    case folder(String)

    /// The schemes SwiftTerm finds in plain text, less file: (a path below) and those that run something.
    private static let schemes: Set<String> = ["http", "https", "mailto", "ftp", "ssh", "git", "tel", "magnet", "ipfs", "ipns", "gemini", "gopher", "news"]

    /// Nil for anything else: an unknown scheme, or a path that does not exist from `cwd`.
    static func resolve(_ link: String, cwd: String) -> TerminalLink? {
        var text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.count >= 2, let first = text.first, first == text.last, "\"'`".contains(first) { text = String(text.dropFirst().dropLast()) }
        if text.hasSuffix(":") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased() {
            if schemes.contains(scheme) { return .web(text) }
            if scheme == "file" { text = url.path }  // percent-decoded
        }
        for (path, line, column) in candidates(text) {
            if let (far, _) = Far.at(cwd) {  // where a path may start with a drive
                let whole = path.hasPrefix("/") || path.dropFirst().first == ":" || path.hasPrefix(#"\\"#)
                let full = (whole ? FarPath.here(path, on: far.id) : cwd + "/" + path.replacingOccurrences(of: #"\"#, with: "/")) as NSString
                guard let folder = CodeFiles.isFolder(full.standardizingPath) else { continue }
                if !folder { return .file(full.standardizingPath, line: line, column: column) }
                if line == nil { return .folder(full.standardizingPath) }
                continue
            }
            let full = (path.hasPrefix("/") || path.hasPrefix("~") ? (path as NSString).expandingTildeInPath : cwd + "/" + path) as NSString
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: full.standardizingPath, isDirectory: &isDir) else { continue }
            if !isDir.boolValue { return .file(full.standardizingPath, line: line, column: column) }
            if line == nil { return .folder(full.standardizingPath) }
        }
        return nil
    }

    /// The ways to read `text` as a path: all of it, then without a :line:column or :line at the end. Each also cut
    /// at its spaces from the right, as SwiftTerm runs a path on into the words after it ("/tmp/x is here").
    private static func candidates(_ text: String) -> [(String, Int?, Int?)] {
        var out: [(String, Int?, Int?)] = [(text, nil, nil)]
        let parts = text.components(separatedBy: ":")
        if parts.count >= 2, let last = Int(parts[parts.count - 1]) {
            if parts.count >= 3, let line = Int(parts[parts.count - 2]) { out.append((parts.dropLast(2).joined(separator: ":"), line, last)) }
            out.append((parts.dropLast().joined(separator: ":"), last, nil))
        }
        return out.flatMap { path, line, column in
            var cuts = [(path, line, column)], rest = path
            while let space = rest.lastIndex(of: " ") {
                rest = String(rest[..<space])
                if !rest.isEmpty { cuts.append((rest, nil, nil)) }
            }
            return cuts
        }
    }

    /// The folder in an OSC 7 report, "file://host/path" with the path percent-encoded, or a bare path.
    static func osc7Folder(_ report: String) -> String? {
        if report.hasPrefix("/") { return report }
        guard let url = URL(string: report), url.scheme == "file", !url.path.isEmpty else { return nil }
        return url.path
    }
}
