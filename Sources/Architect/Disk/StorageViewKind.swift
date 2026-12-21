import SwiftUI

/// The views of the Storage sheet, in the order of its rail. The raw value is the name shown; for the machine-wide
/// ones it is also the `DiskItem.section` the rows are filed under.
enum StorageViewKind: String, CaseIterable, Identifiable {
    case overview = "Overview", projects = "Projects", worktrees = "Worktrees", caches = "Caches", build = "Build folders",
         versions = "Versions", claude = "Claude", docker = "Docker", other = "Other", apps = "App caches"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .projects: "folder"
        case .worktrees: "arrow.triangle.branch"
        case .caches: "shippingbox"
        case .build: "hammer"
        case .versions: "number"
        case .claude: "sparkles"
        case .docker: "cube"
        case .other: "questionmark.folder"
        case .apps: "app.dashed"
        }
    }

    var blurb: String {
        switch self {
        case .overview: "Everything developer related on this Mac."
        case .projects: "What each project in Architect costs: build folders, git, worktrees, Docker and Claude."
        case .worktrees: "Worktrees of your projects, and whether main already has everything in them."
        case .caches: "Downloads and caches of developer tools. They come back when needed."
        case .build: "Build output and packages in repositories that are not projects here."
        case .versions: "Runtimes and toolchains you installed. Removing one means installing it again."
        case .claude: "Transcripts and worktrees of folders outside your projects."
        case .docker: "Images, containers, volumes and build cache."
        case .other: "Large folders in ~/.cache that Architect does not know."
        case .apps: "Large caches of other apps in ~/Library/Caches."
        }
    }

    /// The rows this view shows (none for Overview and Projects, which are made of other things).
    @MainActor func items(_ disk: DiskModel, _ projects: [Project]) -> [DiskItem] {
        switch self {
        case .overview, .projects: return []
        case .docker:
            return disk.unclaimed + projects.flatMap { (disk.reports[$0.id]?.items ?? []).filter { [.image, .volume, .container].contains($0.kind) } }
        default: return disk.machine.filter { $0.section == rawValue }
        }
    }

    /// Row count, total and the three largest rows, for the cards of the overview and the rail.
    @MainActor func summary(_ disk: DiskModel, _ projects: [Project]) -> (count: Int, bytes: Int64, top: [(name: String, bytes: Int64)]) {
        if self == .overview { return (0, 0, []) }
        let all: [(name: String, bytes: Int64)]
        if self == .projects {
            all = projects.map { (name: $0.name, bytes: disk.reports[$0.id]?.total ?? 0) }
        } else {
            all = items(disk, projects).map { (name: self == .worktrees ? URL(fileURLWithPath: $0.path ?? $0.name).lastPathComponent : $0.name, bytes: $0.bytes) }
        }
        return (all.count, all.reduce(0) { $0 + $1.bytes }, Array(all.sorted { $0.bytes > $1.bytes }.prefix(3)))
    }

    /// A quiet line when something here can be cleaned.
    @MainActor func hint(_ disk: DiskModel) -> String? {
        if self == .worktrees {
            let n = disk.mergedWorktrees.count
            return n > 0 ? "\(n) worktree\(n == 1 ? "" : "s") already in main" : nil
        }
        let b = disk.cleanable.filter { $0.section == rawValue }.reduce(0) { $0 + $1.bytes }
        return b > 0 ? "\(ByteCountFormatter.string(fromByteCount: b, countStyle: .file)) can be cleaned" : nil
    }
}
