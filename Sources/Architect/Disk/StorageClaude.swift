import Foundation

/// What Claude Code left behind for folders that are not Architect projects.
enum StorageClaude {
    /// The folder a transcript directory stands for: the first "cwd" in its newest transcript.
    private static func cwd(of dir: String) -> String? {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".jsonl") }.map { dir + "/" + $0 }
        let newest = files.max { ((try? fm.attributesOfItem(atPath: $0))?[.modificationDate] as? Date ?? .distantPast) < ((try? fm.attributesOfItem(atPath: $1))?[.modificationDate] as? Date ?? .distantPast) }
        guard let f = newest, let h = FileHandle(forReadingAtPath: f) else { return nil }
        defer { try? h.close() }
        let head = String(decoding: h.readData(ofLength: 1_000_000), as: UTF8.self)
        for line in head.split(separator: "\n", omittingEmptySubsequences: true).prefix(50) {
            if let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let c = o["cwd"] as? String { return c }
        }
        return nil
    }

    /// Blocking. `tmp` is Claude's scratch folder (the Disk tab shows it per project).
    static func scan(home: String, projects: [String], tmp: String = "/private/tmp/claude-\(getuid())") -> [DiskItem] {
        let fm = FileManager.default
        let skip = projects.map { URL(fileURLWithPath: $0).standardized.path }
        func isProject(_ p: String) -> Bool { skip.contains { p == $0 || p.hasPrefix($0 + "/") } }
        var items: [DiskItem] = []
        let base = home + "/.claude/projects"
        for name in ((try? fm.contentsOfDirectory(atPath: base)) ?? []).sorted() {
            let path = base + "/" + name
            guard (try? fm.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeDirectory else { continue }
            let folder = cwd(of: path)
            if let f = folder, isProject(URL(fileURLWithPath: f).standardized.path) { continue }
            let bytes = DiskScan.du(path)
            guard bytes >= DiskScan.minBytes else { continue }
            let gone = folder.map { !fm.fileExists(atPath: $0) } ?? false
            items.append(DiskItem(id: "claude:" + path, kind: .transcripts, name: folder.map { $0.replacingOccurrences(of: home, with: "~") } ?? name,
                                  detail: gone ? "Transcripts · folder no longer exists" : "Transcripts", bytes: bytes, path: path, removal: .trash,
                                  section: StorageSection.claude))
        }
        return items
    }
}
