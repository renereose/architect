import SwiftUI
import AppKit

/// Gives the Settings window what the Settings scene does not: a resizable frame, and a see-through title bar so the
/// sidebar runs up behind the window buttons, as in the main window.
struct SettingsWindowSetup: NSViewRepresentable {
    final class V: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            apply()
            // The Settings scene sets the title bar back after the view is in the window (seen: the title showed and an
            // opaque bar covered the section header), so it is set again once the scene is done and whenever the window
            // comes to the front.
            DispatchQueue.main.async { [weak self] in self?.apply() }
            NotificationCenter.default.addObserver(self, selector: #selector(apply), name: NSWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(apply), name: NSWindow.didUpdateNotification, object: window)
        }

        @objc private func apply() {
            guard let window else { return }
            if !window.styleMask.contains([.resizable, .fullSizeContentView]) { window.styleMask.formUnion([.resizable, .fullSizeContentView]) }
            if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
            if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
        }
    }
    func makeNSView(context: Context) -> NSView { V() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
