import SwiftUI
import AppKit

/// Gives the Settings window what the Settings scene does not: a resizable frame, and a see-through title bar so the
/// sidebar runs up behind the window buttons, as in the main window.
struct SettingsWindowSetup: NSViewRepresentable {
    final class V: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.styleMask.formUnion([.resizable, .fullSizeContentView])
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
    }
    func makeNSView(context: Context) -> NSView { V() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
