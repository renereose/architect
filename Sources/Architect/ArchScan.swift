import Foundation

struct ArchProblem: Error, Equatable { let text: String }

struct ArchNode: Codable, Identifiable, Equatable { var id: String; var name: String?; var detail: String?; var match: String?; var port: Int? }
struct ArchEdge: Codable, Equatable { var from: String; var to: String; var label: String? }
struct ArchFile: Codable, Equatable { var nodes: [ArchNode]; var edges: [ArchEdge]? }

/// The architecture map an agent writes to .architect/architecture.json, and how it meets what runs now.
enum ArchScan {
    static func load(_ root: String) -> Result<ArchFile, ArchProblem>? {
        guard let data = FileManager.default.contents(atPath: root + "/.architect/architecture.json") else { return nil }
        do { return .success(try JSONDecoder().decode(ArchFile.self, from: data)) }
        catch { return .failure(ArchProblem(text: "architecture.json could not be read: \(error.localizedDescription)")) }
    }

    /// Columns left to right; layer = longest path from a node with no incoming edge.
    static func layers(_ f: ArchFile) -> [[String]] {
        let ids = f.nodes.map(\.id), known = Set(ids)
        let edges = (f.edges ?? []).filter { known.contains($0.from) && known.contains($0.to) && $0.from != $0.to }
        var layer = Dictionary(ids.map { ($0, 0) }, uniquingKeysWith: { a, _ in a })
        for _ in 0..<ids.count {  // a cycle stops growing when the passes run out
            var changed = false
            for e in edges where layer[e.to]! < layer[e.from]! + 1 { layer[e.to] = layer[e.from]! + 1; changed = true }
            if !changed { break }
        }
        var seen = Set<String>(), cols: [Int: [String]] = [:]
        for id in ids where seen.insert(id).inserted { cols[layer[id]!, default: []].append(id) }
        return cols.keys.sorted().map { cols[$0]! }
    }

    /// The card that runs this node; a running card wins over a stopped one.
    static func status(_ n: ArchNode, _ cards: [RuntimeCard]) -> RuntimeCard? {
        let key = n.match ?? n.id
        let hits = cards.filter { c in
            (n.port.map { c.ports.contains($0) } ?? false) || key.caseInsensitiveCompare(c.name) == .orderedSame
                || ((n.match?.count ?? 0) >= 3 && c.command.contains(n.match!))
        }
        return hits.first { $0.origin != .stopped } ?? hits.first
    }

    static let prompt = "Map this project's architecture and write it to .architect/architecture.json (create the folder). Read the compose files, the package scripts (package.json, Makefile, Procfile and similar) and the main imports and clients to find the services, datastores, queues, workers and frontends, and how they talk to each other. Use this JSON shape: {\"nodes\":[{\"id\":\"api\",\"name\":\"API\",\"detail\":\"what it is, one short phrase\",\"match\":\"compose service name or the process name that runs it\",\"port\":8080}],\"edges\":[{\"from\":\"web\",\"to\":\"api\",\"label\":\"HTTPS\"}]}. Edges go from the caller to what it calls, with a one-word label (HTTPS, SQL, enqueue, jobs, reads, writes). At most 12 nodes. Leave out match or port when unknown. Write only that file and then stop."
}
