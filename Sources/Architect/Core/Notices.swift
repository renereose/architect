import AppKit
import UserNotifications

/// Tells the owner, while they are looking elsewhere, that Claude finished or waits for them in one of our terminals.
@MainActor
final class Notices: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notices()
    /// Nil under `swift run`: asking for the notification center without an app bundle crashes.
    private let center = Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()

    /// This Mac's terminals. Set by the window.
    weak var terminals: Terminals?
    /// The terminals with a notice that may still be in Notification Center.
    private var told: Set<String> = []

    private override init() {
        super.init()
        center?.delegate = self
    }

    /// What a hook payload is worth telling, or nil. A finished turn comes with the start of Claude's last message.
    nonisolated static func text(_ payload: [String: Any]) -> String? {
        switch payload["hook_event_name"] as? String {
        case "Stop": excerpt(payload["last_assistant_message"] as? String ?? "").map { "Claude finished: " + $0 } ?? "Claude finished."
        // Not its own message: Claude Code 2.1.348 says "needs your permission" when it asks a question, too.
        case "Notification": "Claude is waiting for your answer."
        default: nil
        }
    }

    /// The start of a message on one line, without the marks of its markdown; nil when nothing is left.
    nonisolated static func excerpt(_ message: String, max: Int = 160) -> String? {
        let lines = message.prefix(4000).split(whereSeparator: \.isNewline).map {
            $0.replacingOccurrences(of: #"^\s*(#{1,6}|[-*>])\s+|\*\*|`"#, with: "", options: .regularExpression)
        }
        let text = lines.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { return nil }
        return text.count > max ? text.prefix(max).trimmingCharacters(in: .whitespaces) + "…" : text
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

    /// `project` is what `selectedProject` holds for it, so it may be one of another computer. `terminal` is its id and name.
    func post(_ text: String, title: String, project: String, terminal: (id: String, name: String)?, sound: Bool) {
        guard let center else { NSApp.requestUserAttention(.informationalRequest); return }  // the Dock icon bounces instead
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = terminal?.name ?? ""
        content.body = text
        content.sound = sound ? .default : nil
        content.threadIdentifier = project  // Notification Center stacks them by project
        content.userInfo = ["project": project, "terminal": terminal?.id ?? ""]
        if let terminal { told.insert(terminal.id) }
        // macOS asks the owner the first time only. One per terminal: a newer notice replaces the older one.
        let id = terminal?.id ?? project
        center.requestAuthorization(options: [.alert, .sound]) { allowed, _ in
            if allowed { center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) }
        }
    }

    /// The owner looked at the terminal: its notice is old news.
    func withdraw(_ terminal: String) {
        if told.remove(terminal) != nil { center?.removeDeliveredNotifications(withIdentifiers: [terminal]) }
    }

    /// Also shown while the app is in front: `Store.notify` already left out the terminals being looked at.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.content.sound == nil ? [.banner, .list] : [.banner, .list, .sound]
    }

    /// Clicked: opens that terminal.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let project = info["project"] as? String else { return }
        let terminal = info["terminal"] as? String ?? ""
        await MainActor.run { NSApp.activate(ignoringOtherApps: true) }
        await open(project, terminal: terminal)
    }

    /// Shows a project's Sessions tab with the terminal focused, if it still runs.
    func open(_ project: String, terminal: String) async {
        UserDefaults.standard.set(ProjectTab.sessions.rawValue, forKey: "tab")
        UserDefaults.standard.set(project, forKey: "selectedProject")
        guard !terminal.isEmpty, let id = Remote.project else { return }
        // The click may have started the app, which does not know its terminals at once.
        for _ in 0..<40 {
            guard UserDefaults.standard.string(forKey: "selectedProject") == project else { return }  // the owner went elsewhere
            if let all = RemoteKey(text: project) == nil ? terminals : Remote.shared.shown?.terminals, all.loaded {
                if all.sessions(of: id).contains(where: { $0.id == terminal }) { all.show(terminal, in: id) }
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    // MARK: Next waiting terminal

    /// A terminal that waits for the owner.
    struct Waiting: Equatable {
        var project: String, terminal: String, mark: WorkMark, since: Date
    }

    /// The one to go to from the terminal `current`: those with a question first, then the finished ones, each the
    /// longest waiting first. From one of them the one after it, so pressing again goes through all.
    nonisolated static func next(_ all: [Waiting], after current: String?) -> Waiting? {
        let list = all.sorted { ($1.mark, $0.since, $0.terminal) < ($0.mark, $1.since, $1.terminal) }
        guard let i = list.firstIndex(where: { $0.terminal == current }) else { return list.first }
        return list.count > 1 ? list[(i + 1) % list.count] : nil
    }

    /// Goes to the next terminal, on any computer, that Claude finished in or waits in.
    func openNext() {
        let mine = terminals.map { t in t.waiting { $0.uuidString } } ?? []
        let far = Remote.shared.computers.flatMap { c in c.terminals.waiting { c.key($0)?.text } }
        guard let next = Self.next(mine + far, after: terminals?.front.current?.pane) else {
            return Toast.shared.show("No other terminal is waiting for you")
        }
        Task { await open(next.project, terminal: next.terminal) }
    }
}

extension Terminals {
    /// Those with a question or a finished turn not looked at yet. `key`: what `selectedProject` holds for a project.
    func waiting(key: (UUID) -> String?) -> [Notices.Waiting] {
        sessions.compactMap { s in
            guard let mark = mark(s.id), mark == .needsInput || mark == .done, let project = UUID(uuidString: s.project).flatMap(key) else { return nil }
            return .init(project: project, terminal: s.id, mark: mark, since: work[s.id]?.at ?? .distantPast)
        }
    }
}

extension Store {
    func notify(_ payload: [String: Any]) {
        let terminals = Notices.shared.terminals
        if terminals?.isNested(payload) == true { return }
        // The terminal's own project: Claude may have gone to a folder of another one.
        let s = terminals?.sessions.first { $0.id == payload["architect_terminal"] as? String }
        let own = s.flatMap { s in projects.first { $0.id.uuidString == s.project } }
        guard let p = own ?? (payload["cwd"] as? String).flatMap({ project(forCwd: $0) }).map({ projects[$0] }) else { return }
        notify(payload, for: p, in: terminals)
    }

    /// `computer`: the paired one the project is on. `terminals`: that computer's, or this Mac's.
    func notify(_ payload: [String: Any], for p: Project, in terminals: Terminals?, on computer: String? = nil) {
        guard let text = Notices.text(payload) else { return }
        let s = terminals?.sessions.first { $0.id == payload["architect_terminal"] as? String }
        let looking = s.flatMap { terminals?.inView($0.id) }
            ?? (NSApp.isActive && Remote.project == p.id && UserDefaults.standard.string(forKey: "tab") == ProjectTab.sessions.rawValue)
        let prefs = Preferences.shared, path = p.path
        guard !looking, Notices.wanted(payload, finished: prefs[.notificationsClaudeFinished, project: path],
                                       needsInput: prefs[.notificationsClaudeNeedsInput, project: path]) else { return }
        let key = far.flatMap { f in f.project(p.id).map { RemoteKey(f.id, $0).text } } ?? p.id.uuidString
        Notices.shared.post(text, title: p.name + (computer.map { " on \($0)" } ?? ""), project: key,
                            terminal: s.flatMap { s in terminals.map { (s.id, $0.name(s)) } }, sound: prefs[.notificationsSound, project: path])
    }
}
