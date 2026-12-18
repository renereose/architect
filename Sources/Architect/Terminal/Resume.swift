import Foundation
import Darwin

/// Going back to a Claude Code session whose terminal is gone (the daemon was stopped, crashed, or the Mac
/// restarted): a new terminal in the same folder runs `claude --resume <id>`. Which session ran where comes from
/// the SessionStart hook, and from Send to dev, which picks the id itself (`--session-id`).
enum Resume {
    /// Sessions kept per project.
    static let keep = 30

    /// The line typed into the new terminal. Nil when the id is not a UUID or the command not a command name:
    /// nothing else is ever typed into a shell.
    static func line(_ s: ClaudeSession) -> String? {
        guard UUID(uuidString: s.id) != nil, let c = ClaudeCommand.clean(s.command) else { return nil }
        return "\(c.isEmpty ? ClaudeCommand.standard : c) --resume \(s.id)\n"
    }

    /// `list` once `session` runs in `terminal`. Whatever ran in that terminal before has ended, and a session that
    /// moved here (resumed) keeps its task and name.
    static func record(_ list: [ClaudeSession], session: String, terminal: String, cwd: String, command: String,
                       name: String?, task: UUID?, now: Date = Date()) -> [ClaudeSession] {
        let old = list.first { $0.id == session }
        var list = list.filter { $0.id != session }
        for i in list.indices where list[i].terminal == terminal && list[i].running { list[i].running = false }
        list.append(ClaudeSession(id: session, terminal: terminal, cwd: cwd, command: command,
                                  name: name ?? old?.name ?? "Claude", task: task ?? old?.task, running: true, updated: now))
        // The oldest that ended go first, then the oldest.
        while list.count > keep { list.remove(at: list.firstIndex { !$0.running } ?? 0) }
        return list
    }

    /// Whether a process is Claude Code: its binary lives in …/claude/versions/, or it is called claude.
    static func isClaude(_ pid: Int) -> Bool {
        var path = [CChar](repeating: 0, count: 4096), name = [CChar](repeating: 0, count: 256)
        if proc_pidpath(Int32(pid), &path, 4096) > 0, String(cString: path).contains("/claude/versions/") { return true }
        return proc_name(Int32(pid), &name, 256) > 0 && String(cString: name) == "claude"
    }
}

extension Project {
    /// Sessions that were running when their terminal went away, newest first. `live` are the daemon's terminals.
    func resumable(live: Set<String>) -> [ClaudeSession] {
        (claudeSessions ?? []).filter { $0.running && !live.contains($0.terminal) }.reversed()
    }

    /// The last session started on a task.
    func session(for task: UUID) -> ClaudeSession? {
        claudeSessions?.last { $0.task == task }
    }
}
