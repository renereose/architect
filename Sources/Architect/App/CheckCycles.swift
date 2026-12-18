import Foundation

extension Check {
    /// Cycles and milestones: rollover and its record, upcoming cycles, the active cycle, Start cycle, progress, the
    /// chart, the MCP arguments, and a file from before cycles. The clock is fixed, in UTC.
    @MainActor static func cycles(_ home: String) -> String? {
        cycleRollover() ?? cycleCreation() ?? cycleActive() ?? cycleStart() ?? cycleProgress() ?? cycleTools(home) ?? cycleOldFile()
    }

    private static var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }

    private static func at(_ m: Int, _ d: Int, _ h: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2025, month: m, day: d, hour: h))!
    }

    private static func cycleRollover() -> String? {
        var t = (1...5).map { TaskItem(title: "t\($0)", status: .backlog) }
        t[0].status = .done; t[1].status = .dev; t[2].status = .ready; t[4].status = .canceled
        let a = Cycle(name: "A", start: at(6, 2), end: at(6, 15), startIDs: [t[0], t[1], t[3], t[4]].map(\.id))
        let b = Cycle(name: "B", start: at(6, 16), end: at(6, 29))
        for i in t.indices { t[i].cycle = a.id }
        var p = Project(name: "c", path: "/c", tasks: t, cycles: [a, b])
        p.applyCycles(now: at(6, 15, 12), calendar: utc)
        guard p.cycles![0].record == nil, p.activeCycle(now: at(6, 15, 12), calendar: utc)?.name == "A", p.tasks.allSatisfy({ $0.cycle == a.id }) else { return "rolled over before the end" }
        guard p.applyCycles(now: at(6, 16, 8), calendar: utc) else { return "nothing changed at the end" }
        let r = p.cycles![0].record
        guard r == CycleRecord(ended: at(6, 16), planned: 4, added: 1, completed: 1, rolledOver: 3) else { return "record: \(String(describing: r))" }
        guard p.tasks.filter({ $0.cycle == b.id }).map(\.title) == ["t2", "t3", "t4"], p.tasks[0].cycle == a.id, p.tasks[4].cycle == a.id else { return "who rolled over" }
        guard Set(p.cycles![1].startIDs ?? []) == Set([t[1].id, t[2].id, t[3].id]) else { return "snapshot of the next cycle" }
        guard p.activeCycle(now: at(6, 16, 8), calendar: utc)?.name == "B", p.daysLeft(p.cycles![1], now: at(6, 16, 8), calendar: utc) == 14 else { return "active after rollover" }
        guard !p.applyCycles(now: at(6, 16, 9), calendar: utc), p.cycles![0].record?.rolledOver == 3 else { return "second run changed it" }
        // closed three weeks later with no cycle after it: one is made, and the tasks go there
        var q = p
        q.applyCycles(now: at(7, 1), calendar: utc)
        guard q.cycles!.count == 3, q.cycles![1].record?.rolledOver == 3, q.cycles![2].start == at(7, 7) || q.cycles![2].start != nil, q.tasks[1].cycle == q.cycles![2].id
        else { return "a cycle was not made to roll into: \(q.cycles!.map(\.name))" }
        return nil
    }

    private static func cycleCreation() -> String? {
        var p = Project(name: "c", path: "/c")
        p.cycleSettings = CycleSettings(weeks: 1, startWeekday: 2, cooldownDays: 2, ahead: 0)
        p.applyCycles(now: at(6, 11), calendar: utc)
        guard p.cycles == nil else { return "made cycles with none asked for" }
        p.cycleSettings?.ahead = 2
        p.applyCycles(now: at(6, 11), calendar: utc)
        let c = p.cycles ?? []
        guard c.map(\.name) == ["Cycle 1", "Cycle 2", "Cycle 3"], c.map(\.start) == [at(6, 9), at(6, 18), at(6, 27)],
              c.map(\.end) == [at(6, 15), at(6, 24), at(7, 3)] else { return "upcoming: \(c.map { "\($0.name) \(String(describing: $0.start))" })" }
        guard !p.applyCycles(now: at(6, 11), calendar: utc) else { return "made more than asked" }
        p.applyCycles(now: at(6, 16), calendar: utc)  // the first ended, in its cooldown
        guard p.cycles!.count == 3, p.cycles![0].record?.planned == 0, p.activeCycle(now: at(6, 16), calendar: utc)?.name == "Cycle 2" else { return "after the first ended" }
        p.applyCycles(now: at(6, 26), calendar: utc)  // the second ended too: one more is kept ahead
        guard p.cycles!.count == 4, p.cycles![3].start == at(7, 6) else { return "kept ahead: \(p.cycles!.map { String(describing: $0.start) })" }
        return nil
    }

    private static func cycleActive() -> String? {
        var p = Project(name: "c", path: "/c")
        var done = TaskItem(title: "d", status: .done), open = TaskItem(title: "o", status: .ready)
        let w1 = Cycle(name: "W1"), w2 = Cycle(name: "W2"), sprint = Cycle(name: "S", start: at(6, 2), end: at(6, 8))
        done.cycle = w1.id; open.cycle = w2.id
        p.tasks = [done, open]
        p.cycles = [w1, w2]
        guard p.activeCycle(now: at(6, 10), calendar: utc)?.name == "W2" else { return "a wave of closed tasks was active" }
        p.tasks[1].status = .done
        guard p.activeCycle(now: at(6, 10), calendar: utc) == nil else { return "everything closed, one still active" }
        p.cycles = [Cycle(name: "empty"), w1]
        guard p.activeCycle(now: at(6, 10), calendar: utc)?.name == "empty" else { return "an empty wave counted as finished" }
        p.cycles = [sprint, w2]
        guard p.activeCycle(now: at(6, 8, 23), calendar: utc)?.name == "S", p.activeCycle(now: at(6, 9), calendar: utc)?.name != "S" else { return "a sprint ends after its last day" }
        guard p.daysLeft(sprint, now: at(6, 8, 23), calendar: utc) == 1, p.daysLeft(sprint, now: at(6, 1), calendar: utc) == nil, p.daysLeft(w1, now: at(6, 3), calendar: utc) == nil else { return "days left" }
        // accepted tasks go into the active cycle when asked
        var q = Project(name: "c", path: "/c", tasks: [TaskItem(title: "n", status: .inbox)], cycles: [Cycle(name: "W")])
        let old = q
        q.tasks[0].status = .backlog
        q.addAccepted(since: old, now: at(6, 3))
        guard q.tasks[0].cycle == nil else { return "added without the setting" }
        q.cycleSettings = CycleSettings(autoAdd: true)
        q.addAccepted(since: old, now: at(6, 3))
        guard q.tasks[0].cycle == q.cycles![0].id else { return "accepted task not added" }
        return nil
    }

    private static func cycleStart() -> String? {
        let cycle = Cycle(name: "W")
        var a = TaskItem(title: "a", status: .ready), b = TaskItem(title: "b", status: .ready), c = TaskItem(title: "c", status: .dev)
        var d = TaskItem(title: "d", status: .backlog), outside = TaskItem(title: "x", status: .ready)
        a.cycle = cycle.id; b.cycle = cycle.id; c.cycle = cycle.id; d.cycle = cycle.id
        c.relations = [TaskRelation(kind: .blocks, task: b.id)]
        var p = Project(name: "c", path: "/c", tasks: [a, b, c, d, outside], cycles: [cycle])
        guard p.startable(in: cycle).map(\.title) == ["a"], p.blocked(in: cycle).map(\.title) == ["b"] else { return "start: \(p.startable(in: cycle).map(\.title))" }
        p.tasks.set(c.id) { $0.status = .done }
        guard p.startable(in: cycle).map(\.title) == ["a", "b"], p.blocked(in: cycle).isEmpty else { return "start after the blocker closed" }
        return nil
    }

    private static func cycleProgress() -> String? {
        let m = Milestone(name: "M")
        var t = [TaskItem(title: "a", status: .done), TaskItem(title: "b", status: .ready), TaskItem(title: "c", status: .canceled), TaskItem(title: "d", status: .done)]
        t[0].estimate = 3; t[1].estimate = 5; t[2].estimate = 8
        for i in 0..<3 { t[i].milestone = m.id }
        let p = Project(name: "c", path: "/c", tasks: t, milestones: [m])
        let g = CycleProgress(of: p.tasks(inMilestone: m.id))
        guard g.done == 1, g.total == 2, g.donePoints == 3, g.totalPoints == 8 else { return "milestone progress: \(g)" }
        guard abs(g.fraction - 0.5) < 1e-9, abs(g.pointsFraction - 3.0 / 8) < 1e-9 else { return "fractions" }
        // the chart: joined on the first day, done on the third
        var x = TaskItem(title: "x", status: .done)
        x.createdAt = at(6, 2, 10)
        x.activity = [TaskActivity(date: at(6, 4, 9), who: "you", what: "moved from Review to Done")]
        let cy = Cycle(name: "S", start: at(6, 2), end: at(6, 15))
        x.cycle = cy.id
        let pts = Project(name: "c", path: "/c", tasks: [x], cycles: [cy]).points(of: cy, now: at(6, 5, 12), calendar: utc)
        guard pts.map(\.scope) == [1, 1, 1, 1], pts.map(\.completed) == [0, 0, 1, 1] else { return "chart points: \(pts)" }
        return nil
    }

    @MainActor private static func cycleTools(_ home: String) -> String? {
        let store = Store(), dir = home + "/cycle-tools"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        store.projects = [Project(name: "cyc", path: dir)]
        func call(_ tool: String, _ args: [String: Any]) -> (text: String, error: Bool) {
            let p: [String: Any] = ["architect_mcp": tool, "cwd": dir, "client": "check", "args": args]
            let o = (try? JSONSerialization.jsonObject(with: store.mcp(p))) as? [String: Any] ?? [:]
            return (o["text"] as? String ?? "", o["error"] as? Bool ?? true)
        }
        var p: Project { store.projects[0] }
        guard !call("add_cycle", ["name": "Wave 1", "goal": "Ground"]).error, !call("add_cycle", ["name": "Sprint", "start": "2025-06-02", "end": "2025-06-15"]).error,
              !call("add_milestone", ["name": "Beta", "description": "Usable", "target": "2025-09-01"]).error else { return "add_cycle or add_milestone failed" }
        guard p.cycleList.map(\.name) == ["Wave 1", "Sprint"], p.cycleList[0].goal == "Ground", p.cycleList[0].start == nil, p.cycleList[1].isDated,
              p.milestones?.first?.detail == "Usable", p.milestones?.first?.target != nil else { return "cycle or milestone fields" }
        guard call("add_cycle", ["name": "wave 1"]).text.contains("exists"), p.cycleList.count == 2 else { return "duplicate cycle" }
        for (tool, args) in [("add_cycle", ["name": " "]), ("add_cycle", ["name": "X", "start": "2025-06-02"]), ("add_cycle", ["name": "X", "start": "2025-06-09", "end": "2025-06-02"]),
                             ("add_cycle", ["name": "X", "start": "June", "end": "2025-06-02"]), ("add_milestone", ["name": "Y", "target": "soon"]), ("add_milestone", ["name": ""])]
        as [(String, [String: Any])] where !call(tool, args).error { return "accepted \(tool) \(args)" }
        guard p.cycleList.count == 2, p.milestones?.count == 1 else { return "a refused call added something" }
        guard !call("add_task", ["title": "One", "cycle": "WAVE 1", "milestone": "beta"]).error, let one = p.tasks.last, one.cycle == p.cycleList[0].id, one.milestone == p.milestones![0].id else { return "add_task cycle and milestone" }
        let before = store.projects
        guard call("add_task", ["title": "Two", "cycle": "Nope"]).error, call("add_task", ["title": "Two", "milestone": "Nope"]).error, store.projects == before else { return "unknown cycle accepted" }
        guard !call("add_task", ["title": "Two", "cycle": "Wave 1", "blocked_by": "CYC-1"]).error,
              call("list_tasks", [:]).text == "CYC-1 [inbox cycle Wave 1] One\nCYC-2 [inbox blocked cycle Wave 1] Two" else { return "list_tasks: \(call("list_tasks", [:]).text)" }
        guard call("get_task", ["id": "CYC-1"]).text.contains("Cycle: Wave 1"), call("get_task", ["id": "CYC-1"]).text.contains("Milestone: Beta") else { return "get_task" }
        guard !call("update_task", ["id": "CYC-1", "cycle": "none", "milestone": "none"]).error, p.tasks[0].cycle == nil, p.tasks[0].milestone == nil else { return "update_task none" }
        guard McpServer.instructions.contains("add_cycle"), (McpServer.tools.map { $0["name"] as? String }).contains("add_milestone") else { return "instructions or tool list" }
        return nil
    }

    /// A file from before cycles loads with no cycle fields, applying the clock changes nothing, and saving writes none.
    private static func cycleOldFile() -> String? {
        let old = #"[{"id":"0A000000-0000-4000-8000-000000000009","name":"Old","path":"/old","tasks":[{"title":"T","status":"ready"}],"decisions":[]}]"#
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        guard var p = (try? dec.decode([Project].self, from: Data(old.utf8)))?.first, p.cycles == nil, p.milestones == nil, p.cycleSettings == nil,
              p.tasks[0].cycle == nil, p.tasks[0].milestone == nil else { return "old file did not load" }
        let was = p
        guard !p.applyCycles(now: at(6, 1), calendar: utc), p == was else { return "the clock changed an old project" }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let out = String(decoding: (try? enc.encode(p)) ?? Data(), as: UTF8.self)
        guard !out.contains("cycles"), !out.contains("cycleSettings"), !out.contains("milestones") else { return "empty fields were written" }
        p.cycles = [Cycle(name: "A", goal: "g", start: at(6, 2), end: at(6, 8))]
        p.cycleSettings = CycleSettings(weeks: 3, autoAdd: true)
        guard let back = (try? dec.decode(Project.self, from: enc.encode(p))), back.cycles == p.cycles, back.cycleSettings == p.cycleSettings else { return "cycles did not round trip" }
        return nil
    }
}
