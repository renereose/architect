import SwiftUI

/// Puts a given view behind the board, so the board's key monitor can tell whether a key press is in its window.
struct TaskWindowAnchor: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
