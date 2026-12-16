import SwiftUI

/// The line between the sidebar and the content; drag it to resize the sidebar.
struct SidebarHandle: View {
    @Binding var width: Double
    static let range = 180.0...420.0

    var body: some View {
        Color.clear.frame(width: 6).contentShape(Rectangle())
            .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            // The sidebar starts at the window's left edge, so the pointer's x in the window is its width.
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged {
                width = min(max($0.location.x, Self.range.lowerBound), Self.range.upperBound)
            })
            .accessibilityLabel("Resize sidebar")
    }
}
