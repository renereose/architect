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

    /// One step of a plan Claude wrote: `detail` is then that whole plan, the same for every step of it.
    var isPlanStep: Bool { agentKey?.contains(":plan:") == true }

    /// What "Send to dev" asks Claude to do.
    var prompt: String {
        guard let detail else { return title }
        return title + (isPlanStep ? "\n\nThis task is one step of the plan below. Do only this step.\n\n" : "\n\n") + detail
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
    /// The command that starts Claude Code for this project (see ClaudeCommand). Nil: `claude`.
    var claudeCommand: String?
    var tasks: [TaskItem] = []
    var decisions: [Decision] = []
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
        tasks.filter { $0.status != .done }.count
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
