import Foundation
import CoreGraphics

/// A project's panes as a tree of splits, as iTerm2 keeps them: a node is either one pane, or a row (children side
/// by side) or a stack (children on top of each other) of nodes. Any pane can be split on any side, so a 2×2 grid,
/// or a pane split sideways inside a stack, is a tree like any other.
///
/// Kept tidy by every change: a split has at least two children, and none of a split's children splits the same
/// way as it does (a row in a row is folded into it), so a pane put beside another in a row joins that row.
struct PaneNode: Identifiable, Equatable, Codable {
    var id = UUID().uuidString
    /// The session shown, in a pane; nil in a split.
    var pane: String?
    /// A split's children stand side by side; else on top of each other.
    var row = true
    var children: [PaneNode] = []
    /// The node's room as a share of its parent's, against its siblings' (all 1 is all equal).
    var share = 1.0

    static func leaf(_ id: String, share: Double = 1) -> PaneNode { PaneNode(pane: id, share: share) }
    /// No pane at all: a split without children.
    static var none: PaneNode { PaneNode(id: "none", pane: nil, children: []) }

    /// The panes in reading order: depth first, left to right and top to bottom.
    var ids: [String] { pane.map { [$0] } ?? children.flatMap(\.ids) }

    func contains(_ id: String) -> Bool { pane == id || children.contains { $0.contains(id) } }
}

/// A side of a pane: where a dragged pane lands, or which way focus moves.
enum PaneEdge: CaseIterable {
    case left, right, top, bottom

    /// The side of a pane of `size` that `point` is nearest to, relative to the pane's size.
    static func nearest(_ point: CGPoint, in size: CGSize) -> PaneEdge {
        let x = point.x / max(size.width, 1), y = point.y / max(size.height, 1)
        return [(PaneEdge.left, x), (.right, 1 - x), (.top, y), (.bottom, 1 - y)].min { $0.1 < $1.1 }!.0
    }

    /// Splits that put a pane on this side stand side by side.
    var row: Bool { self == .left || self == .right }
    /// The new pane comes after the target among the split's children.
    var after: Bool { self == .right || self == .bottom }
}

/// The gap between two neighbouring children of a split, for the view to draw and drag.
struct PaneGap: Identifiable {
    var id: String { "\(split)/\(index)" }
    /// The split's node id, and the child the gap comes after.
    let split: String
    let index: Int
    /// Between children side by side (dragged sideways), else between children on top of each other.
    let row: Bool
    /// The gap's own rectangle, and the two children's sizes along the drag.
    let frame: CGRect
    let sizes: (CGFloat, CGFloat)
}

/// What can be done to a project's panes. No views here, so the self-test runs it as the window does.
extension PaneNode {
    /// Without the pane; nil when it was the last. A split left with one child gives way to it.
    func without(_ id: String) -> PaneNode? {
        if pane != nil { return pane == id ? nil : self }
        var out = self
        out.children = children.compactMap { $0.without(id) }
        return out.tidied
    }

    /// `id` put on the `edge` of the pane `target`, taking half of its room: beside it in its split when that
    /// split goes the same way, else in a new split of the two in the target's place. Unchanged when `target` is
    /// not shown.
    func inserting(_ id: String, at target: String, _ edge: PaneEdge) -> PaneNode {
        if pane == target {
            var split = PaneNode(row: edge.row, children: edge.after ? [self, .leaf(id)] : [.leaf(id), self], share: share)
            split.children = split.children.map { var c = $0; c.share = 1; return c }  // halves of the target's room
            return split
        }
        guard pane == nil else { return self }
        var out = self
        for (i, child) in children.enumerated() where child.contains(target) {
            if child.pane == target, row == edge.row {  // a sibling in this split
                let half = child.share / 2
                out.children[i].share = half
                out.children.insert(.leaf(id, share: half), at: edge.after ? i + 1 : i)
            } else {
                out.children[i] = child.inserting(id, at: target, edge)
            }
            break
        }
        return out.tidied ?? out
    }

    /// The pane `id` moved to the `edge` of `target`. Unchanged when either is not shown, or they are the same.
    func moving(_ id: String, to target: String, _ edge: PaneEdge) -> PaneNode {
        guard id != target, contains(id), contains(target), let rest = without(id) else { return self }
        return rest.inserting(id, at: target, edge)
    }

    /// The session `id` shown in the place of the pane `target`, at its size.
    func replacing(_ target: String, with id: String) -> PaneNode {
        if pane == target { var me = self; me.pane = id; return me }
        var out = self
        out.children = children.map { $0.replacing(target, with: id) }
        return out
    }

    /// Every child of every split the same size as its siblings.
    var equalized: PaneNode {
        var out = self
        out.share = 1
        out.children = children.map(\.equalized)
        return out
    }

    /// The split `split` with the gap after child `index` moved: `first` is the share the child before it gets of
    /// the room the two have together.
    func resizing(_ split: String, at index: Int, _ first: Double) -> PaneNode {
        var out = self
        if id == split, children.indices.contains(index + 1) {
            let sum = children[index].share + children[index + 1].share
            out.children[index].share = sum * first
            out.children[index + 1].share = sum * (1 - first)
        } else {
            out.children = children.map { $0.resizing(split, at: index, first) }
        }
        return out
    }

    /// Splits of one child give way to it, and a child that splits the same way as its parent is folded into it,
    /// its children's shares scaled to fit its own.
    private var tidied: PaneNode? {
        guard pane == nil else { return self }
        var flat: [PaneNode] = []
        for child in children {
            if child.pane == nil, child.row == row {
                let sum = child.children.reduce(0) { $0 + $1.share }
                flat += child.children.map { var c = $0; c.share = c.share / max(sum, .ulpOfOne) * child.share; return c }
            } else {
                flat.append(child)
            }
        }
        if flat.isEmpty { return nil }
        if flat.count == 1 { var only = flat[0]; only.share = share; return only }
        var out = self
        out.children = flat
        return out
    }

    /// Each pane's place in `size`, with `gap` between neighbours.
    func frames(in size: CGSize, gap: CGFloat) -> [String: CGRect] {
        var out: [String: CGRect] = [:], gaps: [PaneGap] = []
        layout(in: CGRect(origin: .zero, size: size), gap: gap, frames: &out, gaps: &gaps)
        return out
    }

    /// The gaps between children of every split in `size`, each to drag.
    func gaps(in size: CGSize, gap: CGFloat) -> [PaneGap] {
        var frames: [String: CGRect] = [:], out: [PaneGap] = []
        layout(in: CGRect(origin: .zero, size: size), gap: gap, frames: &frames, gaps: &out)
        return out
    }

    private func layout(in rect: CGRect, gap: CGFloat, frames: inout [String: CGRect], gaps: inout [PaneGap]) {
        if let pane { frames[pane] = rect; return }
        let total = children.reduce(0) { $0 + $1.share }
        let length = Swift.max(0, (row ? rect.width : rect.height) - gap * CGFloat(children.count - 1))
        var at = row ? rect.minX : rect.minY
        var rects: [CGRect] = []
        for child in children {
            let l = length * CGFloat(child.share / Swift.max(total, .ulpOfOne))
            let r = row ? CGRect(x: at, y: rect.minY, width: l, height: rect.height)
                        : CGRect(x: rect.minX, y: at, width: rect.width, height: l)
            rects.append(r)
            child.layout(in: r, gap: gap, frames: &frames, gaps: &gaps)
            at += l + gap
        }
        for i in rects.indices.dropLast() {
            let a = rects[i], b = rects[i + 1]
            let frame = row ? CGRect(x: a.maxX, y: rect.minY, width: gap, height: rect.height)
                            : CGRect(x: rect.minX, y: a.maxY, width: rect.width, height: gap)
            gaps.append(PaneGap(split: id, index: i, row: row, frame: frame,
                                 sizes: row ? (a.width, b.width) : (a.height, b.height)))
        }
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
            return edge.row ? Swift.min(r.maxY, me.maxY) - Swift.max(r.minY, me.minY)
                            : Swift.min(r.maxX, me.maxX) - Swift.max(r.minX, me.minX)
        }
        let best = ids.filter { $0 != id }.map { ($0, touching(frames[$0]!)) }.filter { $0.1 > 0.5 }.max { $0.1 < $1.1 }
        return best?.0
    }

    /// The pane `step` places on in reading order, going round.
    func next(after id: String, by step: Int) -> String? {
        let all = ids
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
