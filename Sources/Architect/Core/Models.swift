import Foundation

enum TaskStatus: String, Codable, CaseIterable, Identifiable {
    /// `inbox` is the triage column: what agents filed, for the owner to accept, decline or mark as a duplicate.
    case inbox, backlog, ready, dev, review, done, canceled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inbox: return "From agents"
        case .backlog: return "Backlog"
        case .ready: return "Ready"
        case .dev: return "In dev"
        case .review: return "Review"
        case .done: return "Done"
        case .canceled: return "Canceled"
        }
    }

    /// Done or canceled: no longer work, so it blocks nothing and counts as finished for a parent.
    var isClosed: Bool { self == .done || self == .canceled }
}

struct TaskItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var status: TaskStatus = .ready
    /// Where the task came from, e.g. "Added by you" or "claude · session name".
    var source: String = "Added by you"
    var createdAt = Date()
    /// Longer brief, e.g. the full plan a task came from. Part of the prompt for "Send to dev".
    var detail: String?
    /// Set on tasks captured from an agent: identifies the agent's own item (session plus its id or text),
    /// so repeated hook events update the task instead of adding it again.
    var agentKey: String?
    /// Who does it: nil nobody, `TaskItem.me` the owner, else how "Send to dev" starts Claude on it (see SendWith:
    /// "" plain Claude, "/work" a command, any other name an agent). Files before 0.3 kept this as "sendWith".
    var assignee: String?
    var priority: TaskPriority = .none
    var labels: [String] = []
    /// The number in its id, "ARC-12" with the project's key. Given once by the store and never reused.
    var number: Int?
    /// Points: one of `TaskItem.estimates`.
    var estimate: Int?
    /// The start of the day it is due, in the owner's time zone. ponytail: moving across time zones can shift it a day.
    var dueDate: Date?
    /// The task this one is a sub-task of.
    var parent: UUID?
    /// Links that start at this task; the other side shows them through `[TaskItem].links(of:)`.
    var relations: [TaskRelation] = []
    /// Set by the store on every change but the order.
    var updatedAt = Date()
    /// Newest last, at most `TaskActivity.cap`.
    var activity: [TaskActivity] = []
    /// The terminal working on it, while in dev: set when an agent in one of Architect's terminals moves it to dev.
    var session: TaskSession?
    /// For milestones and cycles, which come later.
    var milestone: UUID?
    var cycle: UUID?

    static let me = "@me"
    static let estimates = [1, 2, 3, 5, 8]

    /// How "Send to dev" starts Claude on it; nil: as the board does.
    var sendWith: String? {
        get { assignee == Self.me ? nil : assignee }
        set { assignee = newValue }
    }

    /// One step of a plan Claude wrote: `detail` is then that whole plan, the same for every step of it.
    var isPlanStep: Bool { agentKey?.contains(":plan:") == true }

    /// What "Send to dev" asks Claude to do.
    var prompt: String {
        guard let detail else { return title }
        return title + (isPlanStep ? "\n\nThis task is one step of the plan below. Do only this step.\n\n" : "\n\n") + detail
    }
}

/// A link stored once, on the task it starts from: `blocks` the other task, is `related` to it, or is a
/// `duplicate` of it.
struct TaskRelation: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable { case blocks, related, duplicate }
    var kind: Kind
    var task: UUID
}

/// One line of a task's history. A comment has its text in `comment`.
struct TaskActivity: Codable, Hashable {
    var date: Date
    /// "you", or the agent's session name.
    var who: String
    var what: String
    var comment: String?

    static let cap = 200
}

/// A terminal session, by its daemon id, with the name it had when it took the task.
struct TaskSession: Codable, Hashable {
    var id: String
    var name: String
}

enum TaskPriority: String, Codable, CaseIterable, Identifiable {
    case none, low, medium, high, urgent

    var id: String { rawValue }
    var title: String { self == .none ? "No priority" : rawValue.capitalized }
}

/// In an extension so the memberwise initializer stays. Every key but the title is optional, so files written before
/// a field existed (and by agents) still load.
extension TaskItem {
    private enum Legacy: String, CodingKey { case sendWith }

    init(title: String, status: TaskStatus = .ready, sendWith: String?) {
        self.init(title: title, status: status, assignee: sendWith)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        status = try c.decodeIfPresent(TaskStatus.self, forKey: .status) ?? .ready
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "Added by you"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        agentKey = try c.decodeIfPresent(String.self, forKey: .agentKey)
        assignee = try c.decodeIfPresent(String.self, forKey: .assignee)
            ?? decoder.container(keyedBy: Legacy.self).decodeIfPresent(String.self, forKey: .sendWith)
        priority = try c.decodeIfPresent(TaskPriority.self, forKey: .priority) ?? .none
        labels = try c.decodeIfPresent([String].self, forKey: .labels) ?? []
        number = try c.decodeIfPresent(Int.self, forKey: .number)
        estimate = try c.decodeIfPresent(Int.self, forKey: .estimate)
        dueDate = try c.decodeIfPresent(Date.self, forKey: .dueDate)
        parent = try c.decodeIfPresent(UUID.self, forKey: .parent)
        relations = try c.decodeIfPresent([TaskRelation].self, forKey: .relations) ?? []
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        activity = try c.decodeIfPresent([TaskActivity].self, forKey: .activity) ?? []
        session = try c.decodeIfPresent(TaskSession.self, forKey: .session)
        milestone = try c.decodeIfPresent(UUID.self, forKey: .milestone)
        cycle = try c.decodeIfPresent(UUID.self, forKey: .cycle)
    }
}

enum DecisionStatus: String, Codable, CaseIterable {
    case proposed, accepted, rejected, superseded
}

struct Decision: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var rationale: String = ""
    var status: DecisionStatus = .proposed
    var source: String = "Added by you"
    var createdAt = Date()
}

/// A group of tasks worked on together, after the cycle before it. With dates it is a sprint that ends on its end
/// date; without, a wave that ends when its tasks are done. A task points at its cycle with `TaskItem.cycle`.
struct Cycle: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var goal: String?
    var start: Date?
    var end: Date?
    /// The tasks in it when it started, set once by the store on the first run on or after the start day (dated only).
    var startIDs: [UUID]?
    /// Set when a dated cycle has ended: what the end of it found.
    var record: CycleRecord?

    var isDated: Bool { start != nil && end != nil }
}

/// What a dated cycle kept when it ended.
struct CycleRecord: Codable, Hashable {
    var ended: Date
    /// In it when it started.
    var planned: Int
    /// In it at the end but not at the start.
    var added: Int
    var completed: Int
    /// Unfinished tasks that moved on to the next cycle.
    var rolledOver: Int
}

/// Per project; every field optional so older files load, and the getters give the defaults.
struct CycleSettings: Codable, Hashable {
    var weeks: Int?
    /// 1 Sunday ... 7 Saturday, as `Calendar` counts.
    var startWeekday: Int?
    var cooldownDays: Int?
    /// How many cycles that have not started are kept created ahead. 0 or nil: none are made.
    var ahead: Int?
    /// Whether a task accepted from "From agents" goes into the active cycle.
    var autoAdd: Bool?

    var length: Int { Swift.min(8, Swift.max(1, weeks ?? 2)) }
    var weekday: Int { Swift.min(7, Swift.max(1, startWeekday ?? 2)) }
    var cooldown: Int { Swift.min(28, Swift.max(0, cooldownDays ?? 0)) }
    var upcoming: Int { Swift.min(6, Swift.max(0, ahead ?? 0)) }
    var addsAccepted: Bool { autoAdd ?? false }
}

/// A named goal with tasks assigned to it (`TaskItem.milestone`), across cycles.
struct Milestone: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var detail: String?
    var target: Date?
}

struct Project: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var path: String
    /// The git worktree picked as the active folder; nil means the project's own folder.
    var worktree: String?
    /// How "Send to dev" starts Claude (see SendWith). Nil: plain Claude.
    var sendWith: String?
    /// The command that starts Claude Code for this project (see ClaudeCommand). Nil: `claude`.
    var claudeCommand: String?
    var tasks: [TaskItem] = []
    var decisions: [Decision] = []
    /// The prefix of its task ids ("ARC" in "ARC-12"). Nil only in files from before ids: the store sets it.
    var key: String?
    /// The highest task number ever given, so a deleted task's number is not given again.
    var lastNumber: Int?
    /// In order: the first one that is not finished is the active one. Nil in files from before cycles.
    var cycles: [Cycle]?
    var milestones: [Milestone]?
    var cycleSettings: CycleSettings?
    /// The board's own saved views (the built-in ones are not stored), and what the board shows now. Nil in files
    /// from before views.
    var taskViews: [SavedTaskView]?
    var taskBoard: TaskBoardState?
    /// Claude Code sessions seen in this project's terminals, newest last, so one whose terminal is gone can be
    /// resumed (see Resume). Optional so files from before it still read.
    var claudeSessions: [ClaudeSession]?

    /// Where new terminals, "Send to dev" and the code viewer open.
    var activePath: String { worktree ?? path }

    var claude: String { claudeCommand ?? ClaudeCommand.standard }

    /// What removing it from Architect takes along.
    func removalWarning(terminals: Int) -> String {
        func count(_ n: Int, _ word: String) -> String? { n == 0 ? nil : "\(n) \(word)\(n == 1 ? "" : "s")" }
        let lost = [count(tasks.count, "task"), count(decisions.count, "decision")].compactMap { $0 }.joined(separator: " and ")
        return (lost.isEmpty ? "" : "This deletes its \(lost). That can't be undone. ")
            + (count(terminals, "running terminal").map { "\($0) will be stopped. " } ?? "")
            + "The folder itself is not touched."
    }

    var openTaskCount: Int {
        tasks.filter { !$0.status.isClosed }.count
    }
}

/// A Claude Code session that ran in one of the app's terminals.
struct ClaudeSession: Identifiable, Codable, Hashable {
    /// Claude Code's own session id, what `--resume` takes.
    var id: String
    /// The terminal (daemon session id) it ran in last.
    var terminal: String
    var cwd: String
    /// The project's Claude command when it started: another account keeps its sessions elsewhere.
    var command: String
    /// Its topic, or the task it was started on.
    var name: String
    /// The task "Send to dev" started it on.
    var task: UUID?
    /// Claude was still running in the terminal when it was last seen. A gone terminal with this set is resumable.
    var running: Bool = true
    var updated = Date()
}
