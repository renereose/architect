import AppKit

/// The wait between two polls of a tab or the sidebar. Each poll starts helper programs (git, ps, docker) or reads
/// files, for something only a person looking at the window needs. So the wait is three times as long while another
/// app is in front, and lasts for as long as no window of ours can be seen at all: hidden, minimized, covered,
/// on another Space, or the display asleep. Coming back to the app ends the wait at once.
@MainActor
func pollPause(_ seconds: Double) async {
    if NSApp.isActive {
        try? await Task.sleep(for: .seconds(seconds))
    } else {
        await wait(for: NSApplication.didBecomeActiveNotification, atMost: seconds * 3)
    }
    while !Task.isCancelled, !NSApp.occlusionState.contains(.visible) {
        await wait(for: NSApplication.didChangeOcclusionStateNotification, atMost: nil)
    }
}

private func wait(for name: Notification.Name, atMost seconds: Double?) async {
    await withTaskGroup(of: Void.self) { group in
        group.addTask { for await _ in NotificationCenter.default.notifications(named: name) { break } }
        if let seconds { group.addTask { try? await Task.sleep(for: .seconds(seconds)) } }
        await group.next()
        group.cancelAll()
    }
}
