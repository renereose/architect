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
    /// Longer brief, e.g. the full plan a task came from. Used as the prompt for "Send to dev".
    var detail: String?
    /// Set on tasks captured from an agent: identifies the agent's own item (session plus its id or text),
    /// so repeated hook events update the task instead of adding it again.
    var agentKey: String?
}

enum DecisionStatus: String, Codable {
    case proposed, accepted, superseded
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
    var tasks: [TaskItem] = []
    var decisions: [Decision] = []

    /// Where new terminals, "Send to dev" and the code viewer open.
    var activePath: String { worktree ?? path }

    var openTaskCount: Int {
        tasks.filter { $0.status != .done }.count
    }
}
