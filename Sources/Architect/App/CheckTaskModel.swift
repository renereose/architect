import Foundation

extension Check {
    /// The Linear-style task model: an old file, ids, triage, relations, sub-tasks, activity, the MCP tools.
    static func taskModel(_ home: String) -> String? {
        MainActor.assumeIsolated { taskFile() ?? taskIds() ?? taskRules() ?? taskActivity() ?? taskTools(home) }
    }

    /// A projects.json as 0.2.0 wrote it loads, gets a key, numbers in board order and history, and is the same
    /// when saved and loaded again.
    @MainActor private static func taskFile() -> String? {
        let file = supportDir.appendingPathComponent("projects.json")
        let old = #"""
        [{"id":"0A000000-0000-4000-8000-000000000001","name":"Architect","path":"/nonexistent/architect","sendWith":"/work",
          "tasks":[{"id":"0B000000-0000-4000-8000-000000000001","title":"First","status":"ready","source":"Added by you","createdAt":"2025-06-01T10:00:00Z","sendWith":"rev"},
                   {"id":"0B000000-0000-4000-8000-000000000002","title":"Second","status":"inbox","source":"From claude · ba51e5ad","createdAt":"2025-06-02T10:00:00Z","detail":"D","agentKey":"ba51:task:1"},
                   {"id":"0B000000-0000-4000-8000-000000000003","title":"Third","status":"done","source":"Added by you","createdAt":"2025-06-03T10:00:00Z"}],
          "decisions":[{"id":"0C000000-0000-4000-8000-000000000001","title":"Use JSON","rationale":"one file","status":"accepted","source":"Added by you","createdAt":"2025-06-01T10:00:00Z"}]}]
        """#
        try? old.write(to: file, atomically: true, encoding: .utf8)
        let first = Store().projects
        guard first.count == 1, let p = first.first, p.key == "ARC", p.lastNumber == 3, p.sendWith == "/work",
              p.decisions.first?.rationale == "one file" else { return "old file: project \(first)" }
        guard p.tasks.map(\.number) == [1, 2, 3], p.tasks.map(\.title) == ["First", "Second", "Third"],
              p.tasks[0].sendWith == "rev", p.tasks[0].assignee == "rev", p.tasks[1].detail == "D", p.tasks[1].agentKey == "ba51:task:1",
              p.tasks.allSatisfy({ $0.updatedAt == $0.createdAt && $0.relations.isEmpty && $0.parent == nil }) else { return "old file: tasks" }
        guard p.tasks.map({ $0.activity.map(\.what) }) == [["created"], ["created"], ["created"]],
              p.tasks.map({ $0.activity[0].who }) == ["you", "claude · ba51e5ad", "you"], p.tasks[1].activity[0].date == p.tasks[1].createdAt
        else { return "old file: history \(p.tasks.map(\.activity))" }
        guard p.ref(p.tasks[1]) == "ARC-2" else { return "old file: id" }
        let saved = try? Data(contentsOf: file)
        guard saved.map({ String(decoding: $0, as: UTF8.self) })?.contains(#""lastNumber" : 3"#) == true else { return "old file: numbers not saved" }
        guard Store().projects == first, (try? Data(contentsOf: file)) == saved else { return "old file: not the same when loaded again" }
        // a file written now, with a field missing, still decodes
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let partial = #"{"title":"t","number":4,"estimate":3,"relations":[{"kind":"blocks","task":"0B000000-0000-4000-8000-000000000001"}]}"#
        guard let t = try? dec.decode(TaskItem.self, from: Data(partial.utf8)), t.number == 4, t.estimate == 3, t.relations.count == 1,
              t.activity.isEmpty, t.assignee == nil else { return "a task with fields missing did not decode" }
        return nil
    }

    /// Keys from odd names, typed keys, lookup by id key or uuid, numbers never given twice.
    @MainActor private static func taskIds() -> String? {
        let names = ["architect": "ARC", "my-app": "MYA", "42 things": "THI", "Über": "UBE", "日本語": "TSK", "a": "TSK", "ab": "AB",
                     ".dotfiles": "DOT", "": "TSK", "x1y": "XY", "a日本b": "AB"]
        for (name, key) in names where Project.defaultKey(for: name) != key { return "key for \(name): \(Project.defaultKey(for: name))" }
        guard Project.cleanKey(" web ") == "WEB", Project.cleanKey("abcdef") == nil, Project.cleanKey("a") == nil, Project.cleanKey("a1") == nil
        else { return "typed key" }

        var p = Project(name: "web", path: "/p")
        p.tasks = [TaskItem(title: "a"), TaskItem(title: "b"), TaskItem(title: "c")]
        p.assignNumbers()
        guard p.key == "WEB", p.tasks.map(\.number) == [1, 2, 3], p.lastNumber == 3 else { return "numbering" }
        p.tasks.delete([p.tasks[2].id])
        p.tasks.append(TaskItem(title: "d"))
        p.assignNumbers()
        guard p.tasks.map(\.number) == [1, 2, 4], p.lastNumber == 4 else { return "a deleted number came back: \(p.tasks.map(\.number))" }
        p.key = "QQ"
        guard p.lookup("qq-4") == .found(2), p.lookup("QQ-2") == .found(1), p.lookup("QQ-3") == .missing, p.lookup("WEB-1") == .missing,
              p.lookup(String(p.tasks[0].id.uuidString.prefix(6))) == .found(0), p.lookup("") == .missing else { return "lookup" }
        // through the store: a new task is numbered at once, and a delete does not free its number
        let store = Store()
        store.projects = [Project(name: "web", path: "/nonexistent/web")]
        store.projects[0].tasks.append(TaskItem(title: "one"))
        store.projects[0].tasks.append(TaskItem(title: "two"))
        store.projects[0].tasks.delete([store.projects[0].tasks[1].id])
        store.projects[0].tasks.append(TaskItem(title: "three"))
        guard store.projects[0].tasks.map(\.number) == [1, 3], Store().projects[0].lastNumber == 3 else { return "store numbering \(store.projects[0].tasks.map(\.number))" }
        return nil
    }

    /// Triage, relations from both sides, the blocked rule with a loop of blockers, sub-tasks, Send to dev.
    @MainActor private static func taskRules() -> String? {
        var tasks = (0..<8).map { TaskItem(title: "t\($0)", status: $0 < 3 ? .inbox : .ready) }
        let id = tasks.map(\.id)
        tasks.accept(id[0], into: .ready)
        tasks.accept(id[3], into: .backlog)  // not in triage: stays
        guard tasks[0].status == .ready, tasks[3].status == .ready else { return "accept" }
        tasks.decline(id[1], reason: " not needed ")
        guard tasks[1].status == .canceled, tasks[1].activity.last?.comment == "not needed" else { return "decline" }
        guard !tasks.markDuplicate(id[2], of: id[2]), tasks.markDuplicate(id[2], of: id[0]), tasks[2].status == .canceled,
              tasks[2].relations == [TaskRelation(kind: .duplicate, task: id[0])] else { return "duplicate" }
        guard tasks.links(of: id[0]).map({ "\($0.kind)" }) == ["duplicatedBy"], tasks.links(of: id[2]).map(\.kind) == [.duplicateOf] else { return "duplicate links" }

        // 3 blocks 4; done or canceled unblocks; related does not block; one link per pair
        tasks.relate(id[4], .blockedBy, id[3])
        guard tasks[3].relations == [TaskRelation(kind: .blocks, task: id[4])], tasks[4].relations.isEmpty else { return "blocked by is stored on the blocker" }
        guard tasks.isBlocked(id[4]), !tasks.isBlocked(id[3]), tasks.links(of: id[4]).map(\.kind) == [.blockedBy] else { return "blocked" }
        guard tasks.sendCheck(id[4]) == .blocked([id[3]]), tasks.sendCheck(id[3]) == .ok else { return "send check" }
        tasks.set(id[3]) { $0.status = .done }
        guard !tasks.isBlocked(id[4]) else { return "a done blocker still blocks" }
        tasks.set(id[3]) { $0.status = .canceled }
        guard !tasks.isBlocked(id[4]) else { return "a canceled blocker still blocks" }
        tasks.set(id[3]) { $0.status = .ready }
        tasks.relate(id[3], .related, id[4])
        guard !tasks.isBlocked(id[4]), tasks[3].relations == [TaskRelation(kind: .related, task: id[4])] else { return "a new link did not replace the old" }
        guard !tasks.relate(id[5], .blocks, id[5]) else { return "blocked by itself" }
        // a loop of blockers: every task in it blocked, nothing hangs
        var ring = (0..<3).map { TaskItem(title: "r\($0)") }
        ring.relate(ring[0].id, .blocks, ring[1].id); ring.relate(ring[1].id, .blocks, ring[2].id); ring.relate(ring[2].id, .blocks, ring[0].id)
        guard ring.allSatisfy({ ring.isBlocked($0.id) }), ring.links(of: ring[0].id).map(\.kind) == [.blocks, .blockedBy] else { return "blocker loop" }
        ring.unrelate(ring[2].id, ring[0].id)
        guard !ring.isBlocked(ring[0].id), ring.isBlocked(ring[1].id), ring.isBlocked(ring[2].id) else { return "unrelate" }
        // the other way round replaces a link between two tasks
        tasks.relate(id[5], .blocks, id[6]); tasks.relate(id[6], .blocks, id[5])
        guard tasks.isBlocked(id[5]), !tasks.isBlocked(id[6]) else { return "reversed block" }
        tasks.unrelate(id[5], id[6])
        tasks.set(id[6]) { $0.status = .dev }
        guard tasks.sendCheck(id[6]) == .notOpen else { return "a task in dev can be sent" }

        // sub-tasks: 7 has 0, 3, 4, 5 (and 5 has 6); progress leaves canceled out
        for c in [0, 3, 4, 5] { tasks.set(id[c]) { $0.parent = id[7] } }
        tasks.set(id[6]) { $0.parent = id[5] }
        tasks.set(id[0]) { $0.status = .done }
        tasks.set(id[4]) { $0.status = .canceled }
        guard tasks.progress(of: id[7])! == (1, 3), tasks.progress(of: id[1]) == nil else { return "progress \(String(describing: tasks.progress(of: id[7])))" }
        guard !tasks.canSetParent(id[7], of: id[7]), !tasks.canSetParent(id[6], of: id[7]), !tasks.canSetParent(id[5], of: id[7]),
              tasks.canSetParent(id[1], of: id[7]), tasks.canSetParent(nil, of: id[7]), !tasks.canSetParent(UUID(), of: id[7]) else { return "own descendant" }
        guard tasks.closingWithOpenSubtasks([id[7]]) == [id[7]], tasks.closingWithOpenSubtasks([id[7], id[3], id[5], id[6]]).isEmpty,
              tasks.openSubtasks(of: id[7]).map(\.id) == [id[3], id[5]] else { return "closing a parent" }
        var loop = [TaskItem(title: "a"), TaskItem(title: "b")]  // a hand-edited file
        loop[0].parent = loop[1].id; loop[1].parent = loop[0].id
        guard loop.ancestors(of: loop[0].id) == [loop[1].id], !loop.canSetParent(loop[1].id, of: loop[0].id) else { return "parent loop" }
        tasks.delete([id[7], id[3]])
        guard tasks.allSatisfy({ $0.parent != id[7] }), tasks.links(of: id[4]).isEmpty else { return "delete left links" }
        return nil
    }

    /// Activity by "you" and by an agent, wording, coalescing, cap, updatedAt.
    @MainActor private static func taskActivity() -> String? {
        let store = Store()
        store.projects = [Project(name: "act", path: "/nonexistent/act")]
        store.projects[0].tasks = [TaskItem(title: "a", status: .ready), TaskItem(title: "b", status: .inbox)]
        let a = store.projects[0].tasks[0].id, b = store.projects[0].tasks[1].id
        func lines(_ id: UUID) -> [String] { store.projects[0].tasks.task(id)!.activity.map { "\($0.who): \($0.what)" } }
        let created = store.projects[0].tasks[0].updatedAt
        store.projects[0].tasks.set(a) { $0.status = .dev }
        guard lines(a) == ["you: created", "you: moved from Ready to In dev"], store.projects[0].tasks[0].updatedAt >= created else { return "status by you: \(lines(a))" }
        store.acting(as: "Fix login") { store.projects[0].tasks.set(a) { $0.priority = .high; $0.estimate = 3; $0.labels = ["ui"] } }
        guard lines(a).suffix(3) == ["Fix login: set priority to High", "Fix login: added label ui", "Fix login: set estimate to 3 points"] else { return "agent: \(lines(a))" }
        store.projects[0].tasks.set(a) { $0.detail = "x" }
        store.projects[0].tasks.set(a) { $0.detail = "xy" }
        store.projects[0].tasks.set(a) { $0.detail = "xyz" }
        guard lines(a).suffix(2) == ["you: added a description", "you: edited the description"] else { return "coalescing: \(lines(a))" }
        store.projects[0].tasks.decline(b, reason: "no")
        let declined = store.projects[0].tasks.task(b)!.activity
        guard declined.map(\.what) == ["created", "declined", "commented"], declined.last?.comment == "no" else { return "decline: \(declined)" }
        store.projects[0].tasks.relate(a, .blockedBy, b)
        guard lines(a).last == "you: marked as blocked by ACT-2", lines(b).last == "you: marked as blocking ACT-1" else { return "relation both sides" }
        let stamp = store.projects[0].tasks.task(a)!.updatedAt
        store.projects[0].tasks.swapAt(0, 1)
        guard store.projects[0].tasks.task(a)!.updatedAt == stamp, lines(a).last == "you: marked as blocked by ACT-2" else { return "a reorder was recorded" }
        for i in 0..<250 { store.projects[0].tasks.set(a) { $0.activity.append(TaskActivity(date: Date(), who: "you", what: "commented", comment: "\(i)")) } }
        guard store.projects[0].tasks.task(a)!.activity.count == TaskActivity.cap, store.projects[0].tasks.task(a)!.activity.last?.comment == "249" else { return "cap" }
        return nil
    }

    /// Every MCP argument, the id key in place of the uuid prefix, errors that change nothing, the session in dev.
    @MainActor private static func taskTools(_ home: String) -> String? {
        let store = Store(), dir = home + "/task-tools"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        store.projects = [Project(name: "tools", path: dir)]
        func call(_ tool: String, _ args: [String: Any], terminal: String? = nil, topic: String? = nil) -> (text: String, error: Bool) {
            var p: [String: Any] = ["architect_mcp": tool, "cwd": dir, "client": "check", "args": args]
            p["terminal"] = terminal; p["topic"] = topic
            let o = (try? JSONSerialization.jsonObject(with: store.mcp(p))) as? [String: Any] ?? [:]
            return (o["text"] as? String ?? "", o["error"] as? Bool ?? true)
        }
        var tasks: [TaskItem] { store.projects[0].tasks }
        guard call("add_task", ["title": "Parent"]).text == "Filed as TOO-1 in From agents." else { return "add_task answer" }
        let added = call("add_task", ["title": "Child", "priority": "high", "labels": "a, b", "estimate": 3, "parent": "TOO-1", "blocked_by": "too-1", "assignee": "/work"])
        guard !added.error, let child = tasks.last, child.priority == .high, child.labels == ["a", "b"], child.estimate == 3, child.parent == tasks[0].id,
              tasks.isBlocked(child.id), child.assignee == "/work", child.status == .inbox else { return "add_task arguments: \(added)" }
        guard call("list_tasks", [:]).text == "TOO-1 [inbox] Parent\nTOO-2 [inbox high blocked] Child" else { return "list_tasks: \(call("list_tasks", [:]).text)" }
        let detail = call("get_task", ["id": "TOO-1"]).text
        guard detail.hasPrefix("TOO-1 [inbox] Parent"), detail.contains("Blocks: TOO-2"), detail.contains("Sub-tasks 0/1"), detail.contains("Activity:") else { return "get_task: \(detail)" }

        // update_task: every field, by id key or uuid prefix, with a comment, as an agent in a terminal
        let uuid = String(child.id.uuidString.prefix(8)).lowercased()
        let moved = call("update_task", ["id": uuid, "status": "dev", "priority": "none", "estimate": "none", "labels": "", "parent": "none",
                                         "blocked_by": "none", "assignee": "owner", "comment": "Started"], terminal: "T-9", topic: "Fix login")
        guard !moved.error, let c = tasks.task(child.id), c.status == .dev, c.priority == .none, c.estimate == nil, c.labels.isEmpty, c.parent == nil,
              !tasks.isBlocked(c.id), c.assignee == TaskItem.me, c.session == TaskSession(id: "T-9", name: "Fix login") else { return "update_task fields: \(moved)" }
        guard c.activity.last?.comment == "Started", c.activity.last?.who == "Fix login", c.activity.contains(where: { $0.what == "accepted into In dev" && $0.who == "Fix login" })
        else { return "update_task activity: \(c.activity)" }
        _ = call("update_task", ["id": "TOO-2", "status": "review", "assignee": "claude"])
        guard tasks.task(child.id)?.session == nil, tasks.task(child.id)?.assignee == "", tasks.task(child.id)?.activity.last?.who == "check" else { return "leaving dev kept the session" }
        guard !call("update_task", ["id": "TOO-2", "status": "backlog"]).error, !call("update_task", ["id": "TOO-2", "status": "canceled"]).error,
              tasks.task(child.id)?.status == .canceled else { return "backlog and canceled" }
        guard !call("comment_task", ["id": "too-2", "text": "Done half"]).error, tasks.task(child.id)?.activity.last?.comment == "Done half" else { return "comment_task" }
        guard call("get_task", ["id": "TOO-2"]).text.contains("check: \u{201C}Done half\u{201D}") else { return "get_task activity" }

        // errors, and nothing changes on one
        let before = store.projects
        let bad: [(String, [String: Any])] = [
            ("update_task", ["id": "TOO-99", "status": "done"]), ("update_task", ["id": "TOO-1", "status": "inbox"]),
            ("update_task", ["id": "TOO-1", "status": "bogus"]), ("update_task", ["id": "TOO-1"]),
            ("update_task", ["id": "TOO-1", "priority": "high", "estimate": 4]), ("update_task", ["id": "TOO-1", "priority": "huge"]),
            ("update_task", ["id": "TOO-1", "assignee": "a b"]), ("update_task", ["id": "TOO-1", "parent": "TOO-1"]),
            ("update_task", ["id": "TOO-1", "parent": "TOO-77"]), ("update_task", ["id": "TOO-1", "blocked_by": "TOO-1"]),
            ("update_task", ["id": "TOO-1", "blocked_by": "TOO-2, nope"]), ("get_task", ["id": "zzzz"]), ("get_task", [:]),
            ("comment_task", ["id": "TOO-1", "text": " "]), ("comment_task", ["id": "TOO-5", "text": "x"]), ("add_task", ["title": "New", "estimate": "7"]),
            ("list_tasks", ["status": "doing"]),
        ]
        for (tool, args) in bad where !call(tool, args).error { return "accepted \(tool) \(args)" }
        guard store.projects == before else { return "a refused call changed the board" }
        _ = call("update_task", ["id": "TOO-2", "parent": "TOO-1"])
        guard call("update_task", ["id": "TOO-1", "parent": "TOO-2"]).text.contains("loop") else { return "parent loop accepted" }
        return nil
    }
}
