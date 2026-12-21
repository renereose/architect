import Foundation

/// The sections of the Storage sheet, as stored in `DiskItem.section`.
enum StorageSection {
    static let caches = "Caches", build = "Build folders", versions = "Versions", claude = "Claude", other = "Other", apps = "App caches"
    static let order = [caches, build, versions, claude, other, apps]
}

/// Developer storage on the whole Mac. Blocking: call off the main actor.
enum StorageScan {
    /// Every row of the Storage sheet except Docker. `projects` are the folders of Architect's projects, `folders` the
    /// ones the owner chose to search for build folders.
    static func all(home: String = DiskScan.home, projects: [String], folders: [String]) -> [DiskItem] {
        StorageCatalog.scan(home: home)
    }

    /// Whether the row may be removed at all: the last check before anything is trashed or run.
    static func mayRemove(_ item: DiskItem, roots: [String], folders: [String], home: String = DiskScan.home) -> Bool {
        false
    }

    /// Runs the removal of a row that is neither the Trash nor Docker (simulators, worktrees). An error message, or nil.
    static func run(_ removal: DiskItem.Removal) -> String? {
        "Not supported yet"
    }

    /// Stopped containers, dangling images and the build cache, never volumes. An error message, or nil.
    static func dockerUnused() -> String? {
        "Not supported yet"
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
