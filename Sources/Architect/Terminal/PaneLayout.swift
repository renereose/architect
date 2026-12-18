import Foundation
import CoreGraphics

/// Panes of one project that sit on top of each other. The columns stand side by side.
struct PaneColumn: Identifiable, Equatable {
    var id = UUID().uuidString
    var ids: [String]  // session ids, top to bottom
    /// The column's width as a share of the row, against the other columns' (all 1 is all equal).
    var width = 1.0
    /// Each pane's height as a share of the column, the same way; a missing one is 1.
    var heights: [String: Double] = [:]

    func height(_ id: String) -> Double { heights[id] ?? 1 }
}

/// A side of a pane: where a dragged pane lands, or which way focus moves.
enum PaneEdge: CaseIterable {
    case left, right, top, bottom

    /// The side of a pane of `size` that `point` is nearest to, relative to the pane's size.
    static func nearest(_ point: CGPoint, in size: CGSize) -> PaneEdge {
        let x = point.x / max(size.width, 1), y = point.y / max(size.height, 1)
        return [(PaneEdge.left, x), (.right, 1 - x), (.top, y), (.bottom, 1 - y)].min { $0.1 < $1.1 }!.0
    }
}

/// What can be done to a project's panes. No views here, so the self-test runs it as the window does.
extension Array where Element == PaneColumn {
    func position(of id: String) -> (column: Int, row: Int)? {
        for (c, column) in enumerated() { if let r = column.ids.firstIndex(of: id) { return (c, r) } }
        return nil
    }

    /// Without the pane. A column left empty goes; the others share its room.
    func without(_ id: String) -> [PaneColumn] {
        compactMap { column in
            var column = column
            column.ids.removeAll { $0 == id }
            column.heights[id] = nil
            return column.ids.isEmpty ? nil : column
        }
    }

    /// `id` put on the `edge` of `target`: a column of its own beside it, or above or below it in its column. It takes
    /// half of the target's room.
    func moving(_ id: String, to target: String, _ edge: PaneEdge) -> [PaneColumn] {
        guard id != target, position(of: id) != nil else { return self }
        var columns = without(id)
        guard let (c, r) = columns.position(of: target) else { return self }
        switch edge {
        case .left, .right:
            columns[c].width /= 2
            columns.insert(PaneColumn(ids: [id], width: columns[c].width), at: edge == .left ? c : c + 1)
        case .top, .bottom:
            let half = columns[c].height(target) / 2
            columns[c].heights[target] = half
            columns[c].heights[id] = half
            columns[c].ids.insert(id, at: edge == .top ? r : r + 1)
        }
        return columns
    }

    /// Every pane the same width as the others in its row of columns, and the same height as the others in its column.
    var equalized: [PaneColumn] { map { var c = $0; c.width = 1; c.heights = [:]; return c } }

    /// Each pane's place in `size`, with `gap` between neighbours.
    func frames(in size: CGSize, gap: CGFloat) -> [String: CGRect] {
        var out: [String: CGRect] = [:]
        let total = reduce(0) { $0 + $1.width }
        let width = Swift.max(0, size.width - gap * CGFloat(count - 1))
        var x: CGFloat = 0
        for column in self {
            let w = width * CGFloat(column.width / total)
            let sum = column.ids.reduce(0) { $0 + column.height($1) }
            let height = Swift.max(0, size.height - gap * CGFloat(column.ids.count - 1))
            var y: CGFloat = 0
            for id in column.ids {
                let h = height * CGFloat(column.height(id) / sum)
                out[id] = CGRect(x: x, y: y, width: w, height: h)
                y += h + gap
            }
            x += w + gap
        }
        return out
    }

    /// The pane that touches `id` on `edge`; of several, the one that shares the longest stretch of that edge.
    func neighbour(of id: String, _ edge: PaneEdge) -> String? {
        let frames = frames(in: CGSize(width: 1000, height: 1000), gap: 0)
        guard let me = frames[id] else { return nil }
        func touching(_ r: CGRect) -> CGFloat {
            let across: (CGFloat, CGFloat)  // the two edges that meet, then the overlap along them
            switch edge {
            case .left: across = (r.maxX, me.minX)
            case .right: across = (r.minX, me.maxX)
            case .top: across = (r.maxY, me.minY)
            case .bottom: across = (r.minY, me.maxY)
            }
            guard abs(across.0 - across.1) < 0.5 else { return 0 }
            return edge == .left || edge == .right ? Swift.min(r.maxY, me.maxY) - Swift.max(r.minY, me.minY)
                                                   : Swift.min(r.maxX, me.maxX) - Swift.max(r.minX, me.minX)
        }
        let best = flatMap(\.ids).filter { $0 != id }.map { ($0, touching(frames[$0]!)) }.filter { $0.1 > 0.5 }.max { $0.1 < $1.1 }
        return best?.0
    }

    /// The pane `step` places on in reading order (columns left to right, each top to bottom), going round.
    func next(after id: String, by step: Int) -> String? {
        let all = flatMap(\.ids)
        guard all.count > 1, let i = all.firstIndex(of: id) else { return nil }
        return all[((i + step) % all.count + all.count) % all.count]
    }
}

extension Array where Element: Identifiable {
    /// The element `id` moved to the place of `target`: after it when it came from above, before it when from below.
    /// The sidebar's drag and drop, for terminals and for projects.
    func moving(_ id: Element.ID, to target: Element.ID) -> [Element] {
        guard let from = firstIndex(where: { $0.id == id }), let to = firstIndex(where: { $0.id == target }), from != to else { return self }
        var out = self
        out.insert(out.remove(at: from), at: to)
        return out
    }
}
