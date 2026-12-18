import AppKit
import SwiftUI

/// One short message at the bottom of the window that goes by itself: "Saved", "Sent to dev", "Copied". A new one
/// takes the place of the last. Use it from the main thread.
@MainActor @Observable
final class Toast {
    static let shared = Toast()
    struct Message: Equatable { let id = UUID(); let text: String; let icon: String }
    private(set) var message: Message?

    func show(_ text: String, icon: String = "checkmark") {
        let m = Message(text: text, icon: icon)
        withAnimation(Motion.fast) { message = m }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if message == m { withAnimation(Motion.slow) { message = nil } }
        }
    }

    /// Puts text on the clipboard and says so.
    func copy(_ text: String, _ what: String = "Copied") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        show(what, icon: "doc.on.doc")
    }
}

/// The toast, for an overlay at the bottom of a window.
struct ToastView: View {
    private var toast: Toast { .shared }

    var body: some View {
        ZStack {
            if let m = toast.message {
                Label(m.text, systemImage: m.icon).font(.ui(.body, .medium)).foregroundStyle(Theme.primary)
                    .padding(.horizontal, Space.l).frame(height: Height.control)
                    .background(Theme.card, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                    .id(m.id)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.bottom, Space.xxl).allowsHitTesting(false)
    }
}
