import Foundation
import Observation

/// Pure parts of "What's new": reading `CHANGELOG.md` and choosing what to show. No disk, no clock, so the
/// self-test can run them.
enum WhatsNewRules {
    /// One released version's section of the changelog.
    struct Entry: Equatable {
        var version: String   // "0.3.1"
        var date: String      // "2026-12-18", or "" when the heading has none
        var blocks: [Block]
    }

    enum Block: Equatable {
        case heading(String)     // "### Added"
        case bullet(String)      // "- …", continuation lines joined
        case paragraph(String)   // plain lines, joined
    }

    /// The released versions, in the order of the file (newest first). Skips "Unreleased", headings that are not a
    /// version, and the link lines at the end. Relative links are made to point at the file in that version's tag.
    static func parse(_ markdown: String, repository: String = "https://github.com/renereose/architect") -> [Entry] {
        var entries: [Entry] = []
        var current: Entry?
        var pending: Block?
        func flush() { if let p = pending { current?.blocks.append(p) }; pending = nil }
        func close() { flush(); if let c = current { entries.append(c) }; current = nil }

        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if raw.hasPrefix("## ") {
                close()
                // "## [0.3.1] - 2026-12-18" or "## 0.3.1"
                let rest = raw.dropFirst(3)
                let name = rest.split(separator: " ", maxSplits: 1).first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "[]")) } ?? ""
                guard UpdateRules.numbers(name) != nil else { continue }
                let date = rest.split(separator: " ").last.map(String.init).flatMap { $0.count == 10 && $0.first?.isNumber == true ? $0 : nil } ?? ""
                current = Entry(version: name, date: date, blocks: [])
                continue
            }
            guard let version = current?.version else { continue }
            let link = { (s: String) in absolute(s, base: "\(repository)/blob/v\(version)/") }
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("["), line.contains("]: ") { flush(); continue }   // link reference definitions
            if line.hasPrefix("#") {
                flush(); current?.blocks.append(.heading(link(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))); continue
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flush(); pending = .bullet(link(String(line.dropFirst(2)))); continue
            }
            switch pending {
            case .bullet(let t) where raw.hasPrefix(" "): pending = .bullet(t + " " + link(line))
            case .paragraph(let t): pending = .paragraph(t + " " + link(line))
            default: flush(); pending = .paragraph(link(line))
            }
        }
        close()
        return entries
    }

    /// Markdown links that are relative paths ("docs/SETTINGS.md") made absolute; web, mail and anchor links stay.
    static func absolute(_ text: String, base: String) -> String {
        var out = "", rest = Substring(text)
        while let r = rest.range(of: "](") {
            out += rest[..<r.upperBound]; rest = rest[r.upperBound...]
            if !(rest.hasPrefix("http:") || rest.hasPrefix("https:") || rest.hasPrefix("mailto:") || rest.hasPrefix("#")) {
                while rest.hasPrefix("../") { rest = rest.dropFirst(3) }
                if rest.hasPrefix("./") { rest = rest.dropFirst(2) }
                out += base
            }
        }
        return out + rest
    }

    /// The versions to show at launch, newest first: those after `lastSeen` up to and including `running`.
    /// Nothing on a first run (the welcome wizard is showing), for a build without a version, or when the running
    /// version is not newer than the last one seen. Data from a version before this existed (`lastSeen` nil on a
    /// store that is not new) gets the running version's notes only, since where it came from is unknown.
    static func toShow(_ entries: [Entry], running: String?, lastSeen: String?, isNew: Bool) -> [Entry] {
        guard let running, !isNew else { return [] }
        guard let lastSeen else { return entries.filter { same($0.version, running) } }
        guard UpdateRules.isNewer(running, than: lastSeen) else { return [] }
        return entries.filter { UpdateRules.isNewer($0.version, than: lastSeen) && !UpdateRules.isNewer($0.version, than: running) }
    }

    /// Every released version up to the running one, for Help › What's New; all of them for a build without a version.
    static func history(_ entries: [Entry], running: String?) -> [Entry] {
        guard let running else { return entries }
        return entries.filter { !UpdateRules.isNewer($0.version, than: running) }
    }

    static func same(_ a: String, _ b: String) -> Bool {
        UpdateRules.numbers(a) != nil && !UpdateRules.isNewer(a, than: b) && !UpdateRules.isNewer(b, than: a)
    }
}

/// After an update, the changelog's sections for the versions in between. Shows nothing by itself: `WhatsNewView`
/// is a sheet on `showing`.
@MainActor @Observable
final class WhatsNew {
    static let shared = WhatsNew()

    var showing = false
    private(set) var entries: [WhatsNewRules.Entry] = []
    /// True when opened after an update, false from Help › What's New.
    private(set) var afterUpdate = false

    /// Nil for a build started with `swift run`.
    let running = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    /// The version that last ran on this data. Kept beside the data, so a test copy (ARCHITECT_HOME) has its own.
    nonisolated static var lastSeenFile: URL { supportDir.appendingPathComponent("last-version") }

    /// The packaged app's copy (release.sh puts it in Contents/Resources), else the one in this checkout.
    nonisolated static func changelog() -> String? {
        let file = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../CHANGELOG.md").standardizedFileURL
        return try? String(contentsOf: file, encoding: .utf8)
    }

    /// At launch: shows what changed since the version that last ran here, and records this one.
    func start(isNew: Bool) {
        guard let running else { return }
        let read = (try? String(contentsOf: Self.lastSeenFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let lastSeen = read?.isEmpty == false ? read : nil
        if lastSeen != running { try? Data(running.utf8).write(to: Self.lastSeenFile, options: .atomic) }
        let show = WhatsNewRules.toShow(WhatsNewRules.parse(Self.changelog() ?? ""), running: running, lastSeen: lastSeen, isNew: isNew)
        guard !show.isEmpty else { return }
        entries = show; afterUpdate = true; showing = true
    }

    /// Help › What's New: every version up to this one.
    func open() {
        entries = WhatsNewRules.history(WhatsNewRules.parse(Self.changelog() ?? ""), running: running)
        afterUpdate = false; showing = true
    }
}
