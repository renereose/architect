import AppKit
import UserNotifications

/// Tells the owner, while they are looking elsewhere, that Claude finished or waits for them in one of our terminals.
@MainActor
final class Notices: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notices()
    /// Nil under `swift run`: asking for the notification center without an app bundle crashes.
    private let center = Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()

    private override init() {
        super.init()
        center?.delegate = self
    }

    /// What a hook payload is worth telling, or nil.
    nonisolated static func text(_ payload: [String: Any]) -> String? {
        switch payload["hook_event_name"] as? String {
        case "Stop": "Claude finished."
        // Not its own message: Claude Code 2.1.348 says "needs your permission" when it asks a question, too.
        case "Notification": "Claude is waiting for your answer."
        default: nil
        }
    }

    /// Whether the owner wants to be told about this hook event (Settings > Notifications).
    nonisolated static func wanted(_ payload: [String: Any], finished: Bool, needsInput: Bool) -> Bool {
        switch payload["hook_event_name"] as? String {
        case "Stop": finished
        case "Notification": needsInput
        default: false
        }
    }

    /// A notice that belongs to no project, such as a nearly full disk. One per `id`.
    func post(title: String, _ text: String, id: String) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = text
        center.requestAuthorization(options: [.alert, .sound]) { allowed, _ in
            if allowed { center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) }
        }
    }

    /// `project` is what `selectedProject` holds for it, so it may be one of another computer.
    func post(_ text: String, title: String, project: String, sound: Bool) {
        guard let center else { NSApp.requestUserAttention(.informationalRequest); return }  // the Dock icon bounces instead
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = text
        content.sound = sound ? .default : nil
        content.userInfo = ["project": project]
        // macOS asks the owner the first time only. One per project: a newer notice replaces the older one.
        center.requestAuthorization(options: [.alert, .sound]) { allowed, _ in
            if allowed { center.add(UNNotificationRequest(identifier: project, content: content, trigger: nil)) }
        }
    }

    /// Also shown while the app is in front: `Store.notify` already left out the project being looked at.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.content.sound == nil ? [.banner] : [.banner, .sound]
    }

    /// Clicked: opens that project's terminals.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let id = response.notification.request.content.userInfo["project"] as? String else { return }
        await MainActor.run {
            UserDefaults.standard.set(ProjectTab.sessions.rawValue, forKey: "tab")
            UserDefaults.standard.set(id, forKey: "selectedProject")
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

extension Store {
    func notify(_ payload: [String: Any]) {
        guard let cwd = payload["cwd"] as? String, let i = project(forCwd: cwd) else { return }
        notify(payload, for: projects[i])
    }

    /// `computer`: the paired one the project is on.
    func notify(_ payload: [String: Any], for p: Project, on computer: String? = nil) {
        guard let text = Notices.text(payload) else { return }
        let looking = NSApp.isActive && Remote.project == p.id && UserDefaults.standard.string(forKey: "tab") == ProjectTab.sessions.rawValue
        let prefs = Preferences.shared, path = p.path
        guard !looking, Notices.wanted(payload, finished: prefs[.notificationsClaudeFinished, project: path],
                                       needsInput: prefs[.notificationsClaudeNeedsInput, project: path]) else { return }
        let key = far.flatMap { f in f.project(p.id).map { RemoteKey(f.id, $0).text } } ?? p.id.uuidString
        Notices.shared.post(text, title: p.name + (computer.map { " on \($0)" } ?? ""), project: key, sound: prefs[.notificationsSound, project: path])
    }
}
