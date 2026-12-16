import SwiftUI
import AppKit

/// Lets the hidden title bar region still drag the window; a double-click zooms it to fill the screen.
struct WindowDragArea: NSViewRepresentable {
    private final class V: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.zoom(nil) } else { window?.performDrag(with: event) }
        }
    }
    func makeNSView(context: Context) -> NSView { V() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
