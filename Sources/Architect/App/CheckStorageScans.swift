import Foundation

extension Check {
    /// Build folders, versions and Claude leftovers found in a fake tree, and the removal check applied to them.
    static func storageScans() -> String? {
        let fm = FileManager.default
        let base = NSTemporaryDirectory() + "architect-scans-" + UUID().uuidString
        defer { try? fm.removeItem(atPath: base) }
        let home = base + "/home", work = base + "/work"
        func make(_ dir: String, file: String? = nil, size: Int = 2_000_000) throws {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try Data(count: size).write(to: URL(fileURLWithPath: dir + "/" + (file ?? "blob")))
        }
        func touch(_ path: String) throws { try Data("x".utf8).write(to: URL(fileURLWithPath: path)) }
        do {
            for (repo, marker, dir) in [("node", "package.json", "node_modules"), ("rust", "Cargo.toml", "target"), ("godot", "project.godot", ".godot"), ("mine", "package.json", "node_modules")] {
                try make("\(work)/\(repo)/\(dir)")
                try touch("\(work)/\(repo)/\(marker)")
            }
            try make(work + "/loose/target")
            for d in [".nvm/versions/node/v18.0.0", ".nvm/versions/node/v20.0.0", ".rustup/toolchains/stable-x", ".rustup/toolchains/nightly-x", ".npm/_cacache", ".cache/mystery"] { try make(home + "/" + d) }
            for (name, cwd) in [("a", work), ("b", work + "/deleted")] {
                try fm.createDirectory(atPath: "\(home)/.claude/projects/\(name)", withIntermediateDirectories: true)
                let line = "{\"type\":\"user\",\"cwd\":\"\(cwd)\"}\n" + String(repeating: " ", count: 2_000_000)
                try Data(line.utf8).write(to: URL(fileURLWithPath: "\(home)/.claude/projects/\(name)/s.jsonl"))
            }
        } catch { return "could not make the fake tree: \(error.localizedDescription)" }

        let builds = StorageBuildFolders.scan(folders: [work], projects: [work + "/mine"])
        let names = builds.map { ($0.path ?? "").replacingOccurrences(of: work + "/", with: "") }.sorted()
        if names != ["godot/.godot", "node/node_modules", "rust/target"] { return "build folders were \(names)" }
        let versions = StorageVersions.scan(home: home, active: ["v20.0.0"])
        if versions.count != 4 || versions.filter({ $0.removal == .none }).map(\.name) != ["v20.0.0"] { return "versions were \(versions.map { ($0.name, $0.removal) })" }
        let claude = StorageClaude.scan(home: home, projects: [])
        guard let a = claude.first(where: { $0.path?.hasSuffix("/a") == true }), let b = claude.first(where: { $0.path?.hasSuffix("/b") == true }) else { return "Claude rows were \(claude.map(\.name))" }
        if !b.detail.contains("no longer exists") || a.detail.contains("no longer exists") { return "Claude details were \(a.detail) and \(b.detail)" }

        let caches = StorageCatalog.scan(home: home, otherMin: 2_000_000)
        guard let npm = caches.first(where: { $0.name == "npm cache" }), let other = caches.first(where: { $0.section == StorageSection.other }),
              let node = builds.first(where: { ($0.path ?? "").hasSuffix("node/node_modules") }) else { return "rows missing: \(caches.map(\.name))" }
        func fake(_ section: String, _ path: String) -> DiskItem { DiskItem(id: path, kind: .cache, name: path, detail: "", bytes: 1, path: path, removal: .trash, section: section) }
        func may(_ i: DiskItem) -> Bool { StorageScan.mayRemove(i, roots: [work + "/mine"], folders: [work], home: home) }
        for bad in [fake(StorageSection.caches, home), fake(StorageSection.apps, home + "/Library/Caches"), fake(StorageSection.caches, home + "/.npm"),
                    fake(StorageSection.other, home + "/.cache/x/../../.ssh"), fake(StorageSection.other, home + "/.cache")] where may(bad) { return "mayRemove allowed \(bad.path ?? "")" }
        for good in [npm, other, node] where !may(good) { return "mayRemove refused \(good.path ?? "")" }
        try? fm.removeItem(atPath: work + "/node/package.json")
        if may(node) { return "mayRemove allowed a build folder without its marker file" }
        let gb: Int64 = 1_000_000_000, day = Date().addingTimeInterval(-90_000)
        guard StorageScan.shouldWarn(free: 5 * gb, limitGB: 10, lastWarned: nil), StorageScan.shouldWarn(free: 5 * gb, limitGB: 10, lastWarned: day),
              !StorageScan.shouldWarn(free: 5 * gb, limitGB: 10, lastWarned: Date()), !StorageScan.shouldWarn(free: 50 * gb, limitGB: 10, lastWarned: nil),
              !StorageScan.shouldWarn(free: 5 * gb, limitGB: 0, lastWarned: nil) else { return "low-space warning decided wrongly" }
        guard StorageScan.searchFolders(chosen: ["/x/code"], projects: ["/x/code/a", "/x/work/b", "/x/c", "/x/code/deep/d"], home: "/x") == ["/x/code", "/x/work"]
        else { return "search folders: the projects' parents, without the home folder, repeats, or folders inside another" }
        return nil
    }
}
