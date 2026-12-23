import SwiftUI

/// What the Disk tab and the sidebar show: per project report, machine-wide unclaimed Docker data.
/// Saved to disk.json so sizes appear at once on the next launch.
@MainActor
final class DiskModel: ObservableObject {
    @Published private(set) var reports: [UUID: DiskReport] = [:]
    @Published private(set) var unclaimed: [DiskItem] = []
    @Published private(set) var dockerNote: String?
    /// The computers being scanned, "" for this Mac.
    @Published private var busy: Set<String> = []
    var scanning: Bool { !busy.isEmpty }
    @Published private(set) var machine: [DiskItem] = []
    private(set) var machineScanned: Date?
    @Published private(set) var machineScanning = false
    /// Bytes free on the home volume, read when a scan starts or ends and after a removal.
    @Published private(set) var free: Int64 = StorageScan.freeBytes()

    private struct Saved: Codable { var reports: [String: DiskReport]; var unclaimed: [DiskItem]; var machine: [DiskItem]?; var machineScanned: Date? }
    private let file = supportDir.appendingPathComponent("disk.json")

    init() {
        guard let s = (try? Data(contentsOf: file)).flatMap({ try? JSONDecoder().decode(Saved.self, from: $0) }) else { return }
        reports = Dictionary(uniqueKeysWithValues: s.reports.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
        unclaimed = s.unclaimed
        machine = s.machine ?? []
        machineScanned = s.machineScanned
    }

    private func save() {
        let s = Saved(reports: Dictionary(uniqueKeysWithValues: reports.map { ($0.key.uuidString, $0.value) }), unclaimed: unclaimed, machine: machine, machineScanned: machineScanned)
        try? JSONEncoder().encode(s).write(to: file, options: .atomic)
    }

    var unclaimedTotal: Int64 { unclaimed.reduce(0) { $0 + $1.bytes } }

    /// Scans Docker once, then each project in turn, publishing each report as it finishes.
    func scan(projects: [Project]) {
        if let first = projects.first, let (far, _) = Far.at(first.path) { return scan(projects, on: far) }
        guard busy.insert("").inserted else { return }
        let list = projects.map { ($0.id, $0.path) }
        Task.detached(priority: .utility) {
            let docker = DiskScan.docker()
            await self.setNote(docker.note)
            var rest = docker.data
            for (id, path) in list {
                var (items, roots) = DiskScan.project(path)
                if let d = rest {
                    let c = DiskScan.claim(docker: d, roots: roots)
                    items += c.claimed
                    rest = c.rest
                } else {
                    items += await self.reports[id]?.items.filter { [.image, .volume, .container].contains($0.kind) } ?? []  // keep the last Docker rows
                }
                await self.publish(id, DiskReport(items: items, scanned: Date()))
            }
            await self.finish(rest.map { DiskScan.rows($0) })
        }
    }

    private func scan(_ projects: [Project], on far: Far) {
        guard busy.insert(far.id).inserted else { return }
        Task {
            for p in projects {
                guard let id = far.project(p.id), let rows = await Task.detached(operation: { far.disk(id) }).value else { continue }
                publish(p.id, DiskReport(items: rows, scanned: Date()))
            }
            busy.remove(far.id)
        }
    }

    /// Measures developer storage on the whole Mac; skipped when a scan runs or the last one is under a day old, unless forced.
    func scanMachine(projects: [Project], force: Bool = false) {
        free = StorageScan.freeBytes()
        if machineScanning || (!force && (machineScanned.map { Date().timeIntervalSince($0) < 86_400 } ?? false)) { return }
        machineScanning = true
        let paths = projects.map(\.path), folders = StorageScan.searchFolders(chosen: Preferences.shared[.storageScanFolders], projects: paths)
        Task.detached(priority: .utility) {
            let rows = StorageScan.all(projects: paths, folders: folders)
            await self.finishMachine(rows)
        }
    }

    private func finishMachine(_ rows: [DiskItem]) {
        machine = rows
        machineScanned = Date()
        machineScanning = false
        free = StorageScan.freeBytes()
        save()
    }

    /// Reads free space and posts one notice when it is under the limit in Settings; again only after a day, or after it was over the limit.
    func checkSpace() {
        free = StorageScan.freeBytes()
        let limit = Preferences.shared[.storageWarnBelowGB], key = "storageWarned"
        let last = UserDefaults.standard.object(forKey: key) as? Date
        if free >= Int64(limit) * 1_000_000_000 { UserDefaults.standard.removeObject(forKey: key); return }
        guard StorageScan.shouldWarn(free: free, limitGB: limit, lastWarned: last) else { return }
        UserDefaults.standard.set(Date(), forKey: key)
        let size = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
        Notices.shared.post(title: "Disk almost full", "Only \(size) free. Storage in the sidebar shows what can be cleaned.", id: "storage-low")
    }

    /// Looks at the projects' worktrees again: which exist, and which are already in main.
    func recheckWorktrees(projects: [Project]) async {
        let paths = projects.map(\.path)
        let rows = await Task.detached { StorageWorktrees.scan(projects: paths) }.value
        machine = machine.filter { $0.section != StorageSection.worktrees } + rows
        save()
    }

    /// Worktrees that can go without losing anything: all commits are in main and nothing is uncommitted.
    var mergedWorktrees: [DiskItem] { machine.filter { $0.section == StorageSection.worktrees && $0.merged == true } }

    /// What "Clean all" covers: caches that download again or rebuild, and build folders untouched for 90 days.
    var cleanable: [DiskItem] {
        machine.filter { i in
            guard i.removal == .trash, i.cost == .downloadsAgain || i.cost == .rebuilds else { return false }
            if i.section == StorageSection.caches { return true }
            return i.section == StorageSection.build && (i.changed.map { Date().timeIntervalSince($0) > 90 * 86_400 } ?? false)
        }
    }

    /// Removes the rows one after another, after the user confirmed the list. Returns the errors, one line per row that failed.
    func removeAll(_ items: [DiskItem], roots: [String]) async -> [String] {
        var errors: [String] = []
        for i in items { if let e = await remove(i, roots: roots) { errors.append("\(i.name): \(e)") } }
        return errors
    }

    /// Removes stopped containers, dangling images and the build cache, then measures again.
    func removeUnusedDocker(projects: [Project]) async -> String? {
        let error = await Task.detached { StorageScan.dockerUnused() }.value
        scan(projects: projects)
        return error
    }

    private func setNote(_ n: String?) { dockerNote = n }
    private func publish(_ id: UUID, _ r: DiskReport) { reports[id] = r; save() }
    private func finish(_ rows: [DiskItem]?) {
        if let rows { unclaimed = rows }
        busy.remove("")
        save()
    }

    /// Removes the item after the user confirmed it. Returns an error message, or nil.
    func remove(_ item: DiskItem, roots: [String]) async -> String? {
        let error: String?
        if let path = item.path, let (far, there) = Far.at(path) {
            error = await Task.detached { far.remove(item, at: there) }.value
            if error == nil { for k in reports.keys { reports[k]?.items.removeAll { $0.path == path && $0.id == item.id } }; save() }
            return error
        }
        switch item.removal {
        case .none: return "Nothing to remove"
        case .trash:
            let ok = item.section == nil ? item.path.map { DiskScan.mayTrash($0, roots: roots) } ?? false
                : StorageScan.mayRemove(item, roots: roots, folders: StorageScan.searchFolders(chosen: Preferences.shared[.storageScanFolders], projects: roots))
            guard let p = item.path, ok else { return "Refusing to move that path to the Trash." }
            do { try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil); error = nil } catch { return error.localizedDescription }
        case .simRuntime, .simUnavailable, .worktree:
            guard StorageScan.mayRemove(item, roots: roots, folders: StorageScan.searchFolders(chosen: Preferences.shared[.storageScanFolders], projects: roots)) else { return "Refusing to remove that." }
            let r = item.removal
            error = await Task.detached { StorageScan.run(r) }.value
        case let r:
            error = await Task.detached { DiskScan.dockerRemove(r) }.value
        }
        if error == nil {
            for k in reports.keys { reports[k]?.items.removeAll { $0.id == item.id } }
            unclaimed.removeAll { $0.id == item.id }
            machine.removeAll { $0.id == item.id }
            free = StorageScan.freeBytes()
            save()
        }
        return error
    }
}
