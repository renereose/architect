import SwiftUI

/// The gap between two panes, dragged to share their room differently. A line in the accent colour shows while the
/// pointer is on it.
struct PaneDivider: View {
    /// Between columns (dragged sideways), else between panes of a column.
    let vertical: Bool
    /// The two panes' sizes along the drag, in points.
    let sizes: (CGFloat, CGFloat)
    /// The first pane's new share of the two's room.
    let resize: (Double) -> Void
    @State private var start: (CGFloat, CGFloat)?
    @State private var hover = false

    var body: some View {
        ZStack {
            Color.clear
            if hover || start != nil {
                Rectangle().fill(Theme.accent.opacity(0.7)).frame(width: vertical ? 2 : nil, height: vertical ? nil : 2)
            }
        }
        .contentShape(Rectangle())
        .onHover { inside in
            hover = inside
            if inside { (vertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push() } else { NSCursor.pop() }
        }
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { g in
                let s = start ?? sizes
                if start == nil { start = sizes }
                let total = s.0 + s.1, least = min(vertical ? 160 : 80, total / 2)
                let first = min(max(s.0 + (vertical ? g.translation.width : g.translation.height), least), total - least)
                resize(Double(first / max(total, 1)))
            }
            .onEnded { _ in start = nil })
        .onDisappear { if hover { NSCursor.pop() } }
        .accessibilityHidden(true)
    }
}
