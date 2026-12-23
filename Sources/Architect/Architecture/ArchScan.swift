import Foundation
import CoreGraphics

struct ArchProblem: Error, Equatable { let text: String }

struct ArchNode: Codable, Identifiable, Equatable { var id: String; var name: String?; var detail: String?; var match: String?; var port: Int? }
struct ArchEdge: Codable, Equatable { var from: String; var to: String; var label: String? }
struct ArchFile: Codable, Equatable { var nodes: [ArchNode]; var edges: [ArchEdge]? }

/// The architecture map an agent writes to .architect/architecture.json, and how it meets what runs now.
enum ArchScan {
    static func load(_ root: String) -> Result<ArchFile, ArchProblem>? {
        let path = root + "/.architect/architecture.json", data: Data
        if Far.at(path) != nil {
            guard case .text(let t) = CodeFiles.read(path) else { return nil }
            data = Data(t.utf8)
        } else {
            guard let d = FileManager.default.contents(atPath: path) else { return nil }
            data = d
        }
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

    static let w: CGFloat = 168, h: CGFloat = 72
    private static let vgap: CGFloat = 28, hgap: CGFloat = 110, pad: CGFloat = 24

    /// Node boxes by id in their columns, and the size of the whole graph.
    static func frames(_ f: ArchFile) -> (frames: [String: CGRect], size: CGSize) {
        let cols = layers(f)
        var frames: [String: CGRect] = [:]
        for (c, ids) in cols.enumerated() { for (r, id) in ids.enumerated() {
            frames[id] = CGRect(x: pad + CGFloat(c) * (w + hgap), y: pad + CGFloat(r) * (h + vgap), width: w, height: h)
        } }
        let size = CGSize(width: pad * 2 + CGFloat(cols.count) * w + CGFloat(max(cols.count - 1, 0)) * hgap,
                          height: pad * 2 + CGFloat(cols.map(\.count).max() ?? 0) * (h + vgap) - vgap)
        return (frames, size)
    }

    /// The bezier of an edge between two node boxes.
    static func curve(_ a: CGRect, _ b: CGRect) -> ArchCurve {
        if b.minX > a.maxX {
            let s = CGPoint(x: a.maxX, y: a.midY), t = CGPoint(x: b.minX, y: b.midY)
            return ArchCurve(s: s, c1: CGPoint(x: s.x + 50, y: s.y), c2: CGPoint(x: t.x - 50, y: t.y), t: t)
        }
        // same column or backwards: bulge out to the right of both
        let s = CGPoint(x: a.maxX, y: a.midY), t = CGPoint(x: b.maxX, y: b.midY), x = max(a.maxX, b.maxX) + 70
        return ArchCurve(s: s, c1: CGPoint(x: x, y: s.y), c2: CGPoint(x: x, y: t.y), t: t)
    }

    /// Where each label goes: on its own curve, the first of the midpoint, 1/3, 2/3, then steps of 1/12 outward
    /// whose box (size + margin) misses every box placed before it. A size of .zero means no label. If nothing
    /// fits, the midpoint. ponytail: labels only avoid labels, not other edges' lines.
    static func placeLabels(_ curves: [ArchCurve], sizes: [CGSize]) -> [CGPoint] {
        let steps: [CGFloat] = [0.5, 1 / 3, 2 / 3, 0.42, 0.58, 0.25, 0.75, 0.17, 0.83, 0.1, 0.9]
        var placed: [CGRect] = [], out: [CGPoint] = []
        for (k, sz) in zip(curves, sizes) {
            let box = { (p: CGPoint) in CGRect(x: p.x - sz.width / 2 - 2, y: p.y - sz.height / 2 - 2, width: sz.width + 4, height: sz.height + 4) }
            let spot = steps.map(k.point).first { p in !placed.contains { $0.intersects(box(p)) } } ?? k.point(0.5)
            if sz != .zero { placed.append(box(spot)) }
            out.append(spot)
        }
        return out
    }

    static let prompt = "Map this project's architecture and write it to .architect/architecture.json (create the folder). Read the compose files, the package scripts (package.json, Makefile, Procfile and similar) and the main imports and clients to find the services, datastores, queues, workers and frontends, and how they talk to each other. Use this JSON shape: {\"nodes\":[{\"id\":\"api\",\"name\":\"API\",\"detail\":\"what it is, one short phrase\",\"match\":\"compose service name or the process name that runs it\",\"port\":8080}],\"edges\":[{\"from\":\"web\",\"to\":\"api\",\"label\":\"HTTPS\"}]}. Edges go from the caller to what it calls, with a one-word label (HTTPS, SQL, enqueue, jobs, reads, writes). At most 12 nodes. Leave out match or port when unknown. Write only that file and then stop."
}

struct ArchCurve {
    var s, c1, c2, t: CGPoint
    func point(_ u: CGFloat) -> CGPoint {
        let v = 1 - u, a = v * v * v, b = 3 * v * v * u, c = 3 * v * u * u, d = u * u * u
        return CGPoint(x: a * s.x + b * c1.x + c * c2.x + d * t.x, y: a * s.y + b * c1.y + c * c2.y + d * t.y)
    }
}
