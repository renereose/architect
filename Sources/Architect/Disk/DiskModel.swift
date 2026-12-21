import SwiftUI

/// What the Disk tab and the sidebar show: per project report, machine-wide unclaimed Docker data.
/// Saved to disk.json so sizes appear at once on the next launch.
@MainActor
final class DiskModel: ObservableObject {
    @Published private(set) var reports: [UUID: DiskReport] = [:]
    @Published private(set) var unclaimed: [DiskItem] = []
    @Published private(set) var dockerNote: String?
    @Published private(set) var scanning = false
    @Published private(set) var machine: [DiskItem] = []
    private(set) var machineScanned: Date?
    private var machineScanning = false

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
        guard !scanning else { return }
        scanning = true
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

    /// Measures the known developer storage on the Mac; skipped when a scan runs or the last one is under a day old, unless forced.
    func scanMachine(force: Bool = false) {
        if machineScanning || (!force && (machineScanned.map { Date().timeIntervalSince($0) < 86_400 } ?? false)) { return }
        machineScanning = true
        Task.detached(priority: .utility) {
            let rows = StorageCatalog.scan()
            await self.finishMachine(rows)
        }
    }

    private func finishMachine(_ rows: [DiskItem]) {
        machine = rows
        machineScanned = Date()
        machineScanning = false
        save()
    }

    private func setNote(_ n: String?) { dockerNote = n }
    private func publish(_ id: UUID, _ r: DiskReport) { reports[id] = r; save() }
    private func finish(_ rows: [DiskItem]?) {
        if let rows { unclaimed = rows }
        scanning = false
        save()
    }

    /// Removes the item after the user confirmed it. Returns an error message, or nil.
    func remove(_ item: DiskItem, roots: [String]) async -> String? {
        let error: String?
        switch item.removal {
        case .none: return "Nothing to remove"
        case .trash:
            guard let p = item.path, DiskScan.mayTrash(p, roots: roots) else { return "Refusing to move that path to the Trash." }
            do { try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil); error = nil } catch { return error.localizedDescription }
        case let r:
            error = await Task.detached { DiskScan.dockerRemove(r) }.value
        }
        if error == nil {
            for k in reports.keys { reports[k]?.items.removeAll { $0.id == item.id } }
            unclaimed.removeAll { $0.id == item.id }
            machine.removeAll { $0.id == item.id }
            save()
        }
        return error
    }
}
