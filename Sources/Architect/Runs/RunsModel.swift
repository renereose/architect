import SwiftUI

@MainActor
final class RunsModel: ObservableObject {
    struct Item: Equatable { var id: String; var file: String; var modified: Date }
    @Published private(set) var sessions: [UUID: [Item]] = [:]
    @Published private(set) var runs: [String: Run] = [:]  // by file
    @Published var selected: [UUID: String] = [:]

    func refresh(_ project: Project) async {
        let dirs = project.worktree == nil ? [project.path] : [project.path, project.activePath]
        let claude = project.claude
        let list = await Task.detached { RunsScan.list(dirs: dirs, claude: claude).map { Item(id: $0.id, file: $0.file, modified: $0.modified) } }.value
        if sessions[project.id] != list { sessions[project.id] = list }
        guard let file = selected[project.id].flatMap({ s in list.first { $0.file == s }?.file }) ?? list.first?.file,
              let item = list.first(where: { $0.file == file }) else { return }
        if selected[project.id] == nil { selected[project.id] = file }
        if runs[file]?.modified == item.modified { return }
        let run = await Task.detached { RunsScan.parse(file: file) }.value
        runs[file] = run
        // ponytail: titles of the other sessions show only once they were opened
    }

    /// The sessions touched in the last 10 minutes (at most 4), or else the latest one, parsed.
    func recent(_ project: Project) async -> [Run] {
        let dirs = project.worktree == nil ? [project.path] : [project.path, project.activePath]
        let claude = project.claude
        let list = await Task.detached { RunsScan.list(dirs: dirs, claude: claude) }.value
        let recent = list.filter { Date().timeIntervalSince($0.modified) < 600 }.prefix(4)
        var out: [Run] = []
        for s in recent.isEmpty ? Array(list.prefix(1)) : Array(recent) {
            let file = s.file
            if runs[file]?.modified != s.modified { runs[file] = await Task.detached { RunsScan.parse(file: file) }.value }
            guard var r = runs[file] else { continue }
            r.main.finished = Date().timeIntervalSince(r.modified) > 60  // the cached answer goes stale once the file stops changing
            out.append(r)
        }
        return out
    }
}
