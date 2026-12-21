import Foundation

extension Check {
    /// A fake home with known and unknown caches, scanned: known ones named, the unknown big one listed once.
    static func storageCatalog() -> String? {
        let fm = FileManager.default
        let home = NSTemporaryDirectory() + "architect-storage-" + UUID().uuidString
        defer { try? fm.removeItem(atPath: home) }
        for (dir, size) in [(".npm/_cacache", 2_000_000), (".cargo/registry", 2_000_000), (".cache/mystery", 3_000_000), (".cache/puppeteer", 2_000_000), (".cache/tiny", 1000)] {
            do {
                try fm.createDirectory(atPath: home + "/" + dir, withIntermediateDirectories: true)
                try Data(count: size).write(to: URL(fileURLWithPath: home + "/" + dir + "/blob"))
            } catch { return "could not make the fake home: \(error.localizedDescription)" }
        }
        let rows = StorageCatalog.scan(home: home, otherMin: 2_000_000)
        for name in ["npm cache", "Cargo registry", "Puppeteer browsers"] {
            if !rows.contains(where: { $0.name == name && $0.section == "Caches" }) { return "\(name) was not a row in Caches: \(rows.map(\.name))" }
        }
        let other = rows.filter { $0.section == "Other" }
        if other.count != 1 || !other[0].name.hasSuffix("mystery") { return "Other rows were \(other.map(\.name)), not just mystery" }
        if rows.contains(where: { $0.section == "Other" && $0.name.contains("puppeteer") }) { return "puppeteer was also listed as unknown" }
        if let bad = rows.first(where: { !($0.path ?? "").hasPrefix(home) }) { return "a row was outside the home: \(bad.path ?? "")" }
        return nil
    }
}
