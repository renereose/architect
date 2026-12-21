import Foundation

/// The sections of the Storage sheet, as stored in `DiskItem.section`.
enum StorageSection {
    static let caches = "Caches", build = "Build folders", versions = "Versions", claude = "Claude", worktrees = "Worktrees", other = "Other", apps = "App caches"
    static let order = [caches, build, worktrees, versions, claude, other, apps]
}

/// Developer storage on the whole Mac. Blocking: call off the main actor.
enum StorageScan {
    /// Every row of the Storage sheet except Docker. `projects` are the folders of Architect's projects, `folders` the
    /// ones the owner chose to search for build folders.
    static func all(home: String = DiskScan.home, projects: [String], folders: [String]) -> [DiskItem] {
        // A project's other worktrees are in the Worktrees view with their full size, so their build folders are not listed again.
        let trees = projects.flatMap { DiskScan.worktrees($0) }
        var rows = StorageCatalog.scan(home: home) + StorageBuildFolders.scan(folders: folders, projects: projects + trees)
        rows += StorageVersions.scan(home: home, active: StorageVersions.active(home: home))
        if home == DiskScan.home { rows += StorageVersions.simulators() }
        return rows + StorageClaude.scan(home: home, projects: projects) + StorageWorktrees.scan(projects: projects, home: home)
    }

    /// Where build folders are looked for: the chosen folders, and the folders the projects sit in, since other
    /// repositories usually live next to them. Never the home folder itself.
    static func searchFolders(chosen: [String], projects: [String], home: String = DiskScan.home) -> [String] {
        let parents = projects.map { URL(fileURLWithPath: $0).deletingLastPathComponent().standardized.path }
        var seen = Set<String>()
        let all = (chosen.map { URL(fileURLWithPath: $0).standardized.path } + parents).filter { $0 != home && $0 != "/" && seen.insert($0).inserted }
        return all.filter { f in !all.contains { f.hasPrefix($0 + "/") } }  // a folder inside another one is searched with it
    }

    /// Whether the row may be removed at all: the last check before anything is trashed or run.
    static func mayRemove(_ item: DiskItem, roots: [String], folders: [String], home: String = DiskScan.home) -> Bool {
        func std(_ s: String) -> String { URL(fileURLWithPath: s).standardized.path }
        func parent(_ s: String) -> String { URL(fileURLWithPath: s).deletingLastPathComponent().path }
        let h = std(home)
        if case .simRuntime = item.removal, item.section == StorageSection.versions { return true }
        guard let raw = item.path, raw.hasPrefix("/"), !raw.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else { return false }
        let p = std(raw)
        if [h, h + "/Library", h + "/.cache", h + "/Library/Caches"].contains(p) { return false }
        if (try? FileManager.default.attributesOfItem(atPath: p))?[.type] as? FileAttributeType == .typeSymbolicLink { return false }
        switch item.section {
        case StorageSection.caches:
            return StorageCatalog.entries.contains { $0.paths.contains { h + "/" + $0 == p } }
        case StorageSection.other: return parent(p) == h + "/.cache"
        case StorageSection.apps: return parent(p) == h + "/Library/Caches"
        case StorageSection.build:
            let r = roots.map(std)
            return StorageBuildFolders.hasMarker(forFolderAt: p) && folders.map(std).contains { p.hasPrefix($0 + "/") }
                && !r.contains { p == $0 || p.hasPrefix($0 + "/") }
        case StorageSection.versions:
            return item.removal == .trash && StorageVersions.roots.contains { h + "/" + $0.path == parent(p) }
        case StorageSection.claude: return item.removal == .trash && parent(p) == h + "/.claude/projects"
        case StorageSection.worktrees:
            // Only a path git itself lists as another worktree of one of the projects.
            guard case .worktree(let repo, let path) = item.removal, path == raw, roots.map(std).contains(std(repo)) else { return false }
            return DiskScan.worktrees(repo).contains { $0.realPath == p.realPath }
        default: return false
        }
    }

    /// Runs the removal of a row that is neither the Trash nor Docker (simulators, worktrees). An error message, or nil.
    static func run(_ removal: DiskItem.Removal) -> String? {
        switch removal {
        case .simRuntime(let id): return xcrun(["simctl", "runtime", "delete", id])
        case .simUnavailable: return xcrun(["simctl", "delete", "unavailable"])
        case .worktree(let repo, let path):
            let r = Git.run(["worktree", "remove", path], in: repo)
            return r.ok ? nil : r.out
        default: return "Nothing to remove"
        }
    }

    private static func xcrun(_ args: [String]) -> String? {
        let r = DiskScan.run("/usr/bin/xcrun", args)
        return r.ok ? nil : (r.err.isEmpty ? "xcrun failed" : r.err)
    }

    /// Stopped containers, dangling images and the build cache, never volumes. An error message, or nil.
    static func dockerUnused() -> String? {
        guard let bin = DiskScan.dockerBinary() else { return "Docker not found" }
        for args in [["container", "prune", "-f"], ["image", "prune", "-f"], ["builder", "prune", "-f"]] {
            let r = DiskScan.run(bin, args)
            if !r.ok { return r.err.isEmpty ? "Docker failed" : r.err }
        }
        return nil
    }

    /// Whether to warn about a nearly full disk now: under the limit, and not warned since it was last over it or within a day.
    static func shouldWarn(free: Int64, limitGB: Int, lastWarned: Date?, now: Date = Date()) -> Bool {
        guard limitGB > 0, free > 0, free < Int64(limitGB) * 1_000_000_000 else { return false }
        return lastWarned.map { now.timeIntervalSince($0) > 86_400 } ?? true
    }

    /// Bytes the home volume has free for the user's files.
    static func freeBytes() -> Int64 {
        let v = try? URL(fileURLWithPath: DiskScan.home).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    static func totalBytes() -> Int64 {
        Int64((try? URL(fileURLWithPath: DiskScan.home).resourceValues(forKeys: [.volumeTotalCapacityKey]))?.volumeTotalCapacity ?? 0)
    }
}
