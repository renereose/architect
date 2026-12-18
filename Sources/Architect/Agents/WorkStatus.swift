import Foundation

/// What Claude Code is doing in one terminal, told by its hooks (see HookInstaller). Terminals keeps one per session
/// id; a terminal that never sent an event with its id (a plain shell, or one started before ids existed) has none.
struct WorkState: Equatable {
    enum Status { case working, needsInput, ready, exited }
    var status: Status
    /// Ready and exited only: false until the terminal has been in view since.
    var seen = true
    var at = Date()

    /// The state after one hook event. Claude Code has no event for "the owner answered", so leaving `needsInput`
    /// takes the next event of any kind, or a key typed into the terminal (see Terminals.typed).
    static func after(_ event: [String: Any], _ old: WorkState?) -> WorkState? {
        switch event["hook_event_name"] as? String {
        case "UserPromptSubmit": return WorkState(status: .working)
        case "Notification": return WorkState(status: .needsInput)  // the hook's matcher lets only questions through
        case "Stop", "StopFailure", "Interrupt": return WorkState(status: .ready, seen: false)  // Esc ends a turn without Stop
        // A compaction starts a session in the middle of a turn; any other start waits for its first prompt.
        case "SessionStart" where event["source"] as? String != "compact": return WorkState(status: .ready)
        default:  // a tool or subagent finished: the turn goes on, unless it had already ended
            guard let old, old.status == .needsInput else { return old ?? WorkState(status: .working) }
            return WorkState(status: .working)
        }
    }

    var mark: WorkMark? {
        switch status {
        case .working: .working
        case .needsInput: .needsInput
        case .ready: seen ? .idle : .done
        case .exited: seen ? nil : .exited
        }
    }
}

/// The status a terminal shows, in rising urgency: a folded project shows its most urgent one.
enum WorkMark: Int, Comparable {
    /// `running` is another program than Claude in front, as the daemon sees it (a server, a build, an editor).
    case idle, running, working, exited, done, needsInput

    static func < (a: WorkMark, b: WorkMark) -> Bool { a.rawValue < b.rawValue }

    /// Said by the pane header, next to the mark.
    var label: String {
        switch self {
        case .idle: "Ready"
        case .running: "Running"
        case .working: "Working"
        case .exited: "Exited"
        case .done: "Ready"
        case .needsInput: "Needs input"
        }
    }

    /// The tooltip, and what VoiceOver reads.
    var help: String {
        switch self {
        case .idle: "Claude is waiting for a prompt"
        case .running: "A program is running"
        case .working: "Claude is working"
        case .exited: "Claude exited"
        case .done: "Claude finished, not looked at yet"
        case .needsInput: "Claude is waiting for your answer"
        }
    }

    /// The most urgent mark among some terminals, and how many of them wait for an answer.
    static func rollUp(_ marks: [WorkMark]) -> (mark: WorkMark, needsInput: Int)? {
        marks.max().map { ($0, marks.filter { $0 == .needsInput }.count) }
    }
}
