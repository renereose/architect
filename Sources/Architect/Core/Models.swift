import Foundation

enum TaskStatus: String, Codable, CaseIterable, Identifiable {
    case inbox, ready, dev, review, done

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inbox: return "From agents"
        case .ready: return "Ready"
        case .dev: return "In dev"
        case .review: return "Review"
        case .done: return "Done"
        }
    }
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
    /// How "Send to dev" starts Claude on this task (see SendWith). Nil: as the project does.
    var sendWith: String?
    var priority: TaskPriority = .none
    var labels: [String] = []

    /// One step of a plan Claude wrote: `detail` is then that whole plan, the same for every step of it.
    var isPlanStep: Bool { agentKey?.contains(":plan:") == true }

    /// What "Send to dev" asks Claude to do.
    var prompt: String {
        guard let detail else { return title }
        return title + (isPlanStep ? "\n\nThis task is one step of the plan below. Do only this step.\n\n" : "\n\n") + detail
    }
}

enum TaskPriority: String, Codable, CaseIterable, Identifiable {
    case none, low, medium, high, urgent

    var id: String { rawValue }
    var title: String { self == .none ? "No priority" : rawValue.capitalized }
}

/// In an extension so the memberwise initializer stays. Every key but the title is optional, so files written before
/// priority and labels existed (and by agents) still load.
extension TaskItem {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        status = try c.decodeIfPresent(TaskStatus.self, forKey: .status) ?? .ready
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "Added by you"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        agentKey = try c.decodeIfPresent(String.self, forKey: .agentKey)
        sendWith = try c.decodeIfPresent(String.self, forKey: .sendWith)
        priority = try c.decodeIfPresent(TaskPriority.self, forKey: .priority) ?? .none
        labels = try c.decodeIfPresent([String].self, forKey: .labels) ?? []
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

struct Project: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var path: String
    /// The git worktree picked as the active folder; nil means the project's own folder.
    var worktree: String?
    /// How "Send to dev" starts Claude (see SendWith). Nil: plain Claude.
    var sendWith: String?
    var tasks: [TaskItem] = []
    var decisions: [Decision] = []

    /// Where new terminals, "Send to dev" and the code viewer open.
    var activePath: String { worktree ?? path }

    /// What removing it from Architect takes along.
    func removalWarning(terminals: Int) -> String {
        func count(_ n: Int, _ word: String) -> String? { n == 0 ? nil : "\(n) \(word)\(n == 1 ? "" : "s")" }
        let lost = [count(tasks.count, "task"), count(decisions.count, "decision")].compactMap { $0 }.joined(separator: " and ")
        return (lost.isEmpty ? "" : "This deletes its \(lost). That can't be undone. ")
            + (count(terminals, "running terminal").map { "\($0) will be stopped. " } ?? "")
            + "The folder itself is not touched."
    }

    var openTaskCount: Int {
        tasks.filter { $0.status != .done }.count
    }
}
