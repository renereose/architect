import SwiftUI

/// Lays the Overview's cards out in as many columns as the width holds, each card going to the column that is
/// shortest so far, so a wide window has no empty half and a narrow one gets a single column.
struct OverviewColumns: Layout {
    var minWidth: CGFloat = 340
    var spacing: CGFloat

    /// Cut to 1...4 before it becomes an Int: a stack measures with an infinite width too, and Int(.infinity) traps.
    static func columns(for width: CGFloat, minWidth: CGFloat, spacing: CGFloat) -> Int {
        Int(max(1, min(4, (width + spacing) / (minWidth + spacing))))
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        let n = Self.columns(for: width, minWidth: minWidth, spacing: spacing)
        let w = (width - CGFloat(n - 1) * spacing) / CGFloat(n)
        var heights = Array(repeating: CGFloat(0), count: n)
        let frames = subviews.map { view -> CGRect in
            let c = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            let h = view.sizeThatFits(ProposedViewSize(width: w, height: nil)).height
            let frame = CGRect(x: CGFloat(c) * (w + spacing), y: heights[c], width: w, height: h)
            if h > 0 { heights[c] += h + spacing }
            return frame
        }
        return (frames, max(0, (heights.max() ?? 0) - spacing))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minWidth * 2 + spacing
        return CGSize(width: width, height: place(subviews, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = place(subviews, width: bounds.width).frames
        for (view, f) in zip(subviews, frames) {
            view.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(width: f.width, height: f.height))
        }
    }
}
