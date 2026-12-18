import AppKit

extension Check {
    /// The board's views and keys: grouping and order, two levels and the arrow keys through them, each filter, the
    /// completed window on a fixed clock, saved views through JSON and an older file, and every key as a command.
    static func taskViews() -> String? {
        MainActor.assumeIsolated { viewGroups() ?? viewLevels() ?? viewFilters() ?? viewCompleted() ?? viewFiles() ?? viewKeys() ?? viewRules() }
    }

    private static let viewClock = Date(timeIntervalSince1970: 1_800_000_000)
    private static let sprint = Cycle(id: UUID(uuidString: "C1000000-0000-4000-8000-000000000001")!, name: "Sprint 1")
    private static let beta = Milestone(id: UUID(uuidString: "C2000000-0000-4000-8000-000000000001")!, name: "Beta")

    /// A: ready, high, ui, mine, due day 3, in the sprint. B: backlog, urgent, ui and api, due day 1, Beta, filed by an
    /// agent, blocks D. C: ready, low, assigned to /work. D: in dev, api, in the sprint. E: done, medium, due day 0. F: canceled.
    private static func viewProject() -> Project {
        func task(_ n: Int, _ title: String, _ status: TaskStatus, _ priority: TaskPriority = .none, labels: [String] = [], assignee: String? = nil,
                  due: Double? = nil, cycle: UUID? = nil, milestone: UUID? = nil, agent: Bool = false) -> TaskItem {
            var t = TaskItem(title: title, status: status)
            t.id = UUID(uuidString: String(format: "0D000000-0000-4000-8000-%012d", n))!
            t.number = n; t.priority = priority; t.labels = labels; t.assignee = assignee
            t.createdAt = viewClock.addingTimeInterval(Double(n) * 60); t.updatedAt = t.createdAt
            t.dueDate = due.map { viewClock.addingTimeInterval($0 * 86_400) }
            t.cycle = cycle; t.milestone = milestone
            if agent { t.source = "From claude · ba51e5ad" }
            return t
        }
        var p = Project(name: "Views", path: "/nonexistent/views")
        p.key = "VIE"
        p.cycles = [sprint]; p.milestones = [beta]
        p.tasks = [task(1, "A", .ready, .high, labels: ["ui"], assignee: TaskItem.me, due: 3, cycle: sprint.id),
                   task(2, "B", .backlog, .urgent, labels: ["ui", "api"], due: 1, milestone: beta.id, agent: true),
                   task(3, "C", .ready, .low, assignee: "/work"),
                   task(4, "D", .dev, labels: ["api"], cycle: sprint.id),
                   task(5, "E", .done, .medium, due: 0),
                   task(6, "F", .canceled)]
        p.tasks[1].relations = [TaskRelation(kind: .blocks, task: p.tasks[3].id)]
        return p
    }

    private static func shown(_ groups: [TaskGroup]) -> [String] { groups.map { "\($0.title): " + $0.tasks.map(\.title).joined() } }

    private static func viewGroups() -> String? {
        let p = viewProject()
        var o = TaskViewOptions()
        guard shown(p.arranged(TaskFilters(), options: o)) == ["From agents: ", "Backlog: B", "Ready: AC", "In dev: D", "Review: ", "Done: E"]
        else { return "by status: \(shown(p.arranged(TaskFilters(), options: o)))" }
        o.showEmptyGroups = false
        guard shown(p.arranged(TaskFilters(), options: o)) == ["Backlog: B", "Ready: AC", "In dev: D", "Done: E"] else { return "empty groups hidden" }
        o.showCanceled = true
        guard shown(p.arranged(TaskFilters(), options: o)).last == "Canceled: F" else { return "canceled shown" }
        var f = TaskFilters()
        f[.status] = ["ready", "inbox"]
        o = TaskViewOptions()
        guard shown(p.arranged(f, options: o)) == ["From agents: ", "Ready: AC"] else { return "a status filter limits the empty groups" }
        guard shown(p.arranged(TaskFilters(), search: TaskFilter(query: "vie-3"), options: o)).filter({ !$0.hasSuffix(": ") }) == ["Ready: C"] else { return "search by id" }
        o.showEmptyGroups = false
        let expected: [(TaskField, [String])] = [
            (.priority, ["Urgent: B", "High: A", "Medium: E", "Low: C", "No priority: D"]),
            (.label, ["api: BD", "ui: AB", "No label: CE"]),
            (.assignee, ["You: A", "/work: C", "No assignee: BDE"]),
            (.cycle, ["Sprint 1: AD", "No cycle: BCE"]),
            (.milestone, ["Beta: B", "No milestone: ACDE"]),
        ]
        for (field, titles) in expected {
            o.group = field
            guard shown(p.arranged(TaskFilters(), options: o)) == titles else { return "by \(field): \(shown(p.arranged(TaskFilters(), options: o)))" }
        }
        // the order inside a group
        var q = p
        q.tasks[2].updatedAt = viewClock.addingTimeInterval(10 * 86_400)
        o.group = .milestone
        for (order, titles) in [(TaskOrder.manual, "ACDE"), (.priority, "AECD"), (.created, "EDCA"), (.updated, "CEDA"), (.due, "EACD")] {
            o.order = order
            guard q.arranged(TaskFilters(), options: o).last?.tasks.map(\.title).joined() == titles else { return "order by \(order)" }
        }
        return nil
    }

    private static func viewLevels() -> String? {
        let p = viewProject()
        var o = TaskViewOptions()
        o.subgroup = .priority
        o.showEmptyGroups = false
        let groups = p.arranged(TaskFilters(), options: o)
        let nested = groups.map { g in g.title + "(" + g.subgroups.map { "\($0.title):" + $0.tasks.map(\.title).joined() }.joined(separator: ",") + ")" }
        guard nested == ["Backlog(Urgent:B)", "Ready(High:A,Low:C)", "In dev(No priority:D)", "Done(Medium:E)"] else { return "two levels: \(nested)" }
        let lanes = p.lanes(groups, by: .priority)
        guard lanes.map(\.title) == ["Urgent", "High", "Medium", "Low", "No priority"], taskCell(groups[1], lanes[3]).map(\.title) == ["C"],
              p.lanes(groups, by: .status).isEmpty, p.lanes(groups, by: nil).isEmpty else { return "swimlanes" }
        let id = { (t: String) in p.tasks.first { $0.title == t }!.id }
        let board = TaskNav(groups, lanes: lanes, layout: .board)
        guard board.columns == [[id("B")], [id("A"), id("C")], [id("D")], [id("E")]] else { return "board columns through the lanes" }
        guard board.step(from: id("A"), .down) == id("C"), board.step(from: id("A"), .right) == id("D"), board.step(from: id("C"), .left) == id("B"),
              board.step(from: id("E"), .right) == id("E"), board.step(from: nil, .down) == id("B"), board.step(from: id("B"), .up) == id("B")
        else { return "arrow keys on the board" }
        guard board.cell(of: id("C")) == [id("C")], board.cell(of: nil).count == 5 else { return "select all in a cell" }
        let list = TaskNav(groups, lanes: [], layout: .list)
        guard list.columns == [[id("B"), id("A"), id("C"), id("D"), id("E")]], list.step(from: id("A"), .down) == id("C"),
              list.cell(of: id("A")) == [id("A")] else { return "keys in the list" }
        o.subgroup = nil
        o.layout = .list
        o.group = .label
        let labels = TaskNav(p.arranged(TaskFilters(), options: o), lanes: [], layout: .list)
        guard labels.all.count == 5, labels.cell(of: id("B")) == [id("B"), id("D")] else { return "a task in two groups" }
        return nil
    }

    private static func viewFilters() -> String? {
        let p = viewProject()
        func hits(_ f: TaskFilters) -> String { p.tasks.filter { f.matches($0, in: p.tasks) }.map(\.title).joined() }
        func one(_ field: TaskField, _ values: [String]) -> String { var f = TaskFilters(); f[field] = values; return hits(f) }
        let cases: [(TaskField, [String], String)] = [
            (.status, ["ready"], "AC"), (.priority, ["urgent", "high"], "AB"), (.label, ["api"], "BD"), (.label, [TaskField.none], "CEF"),
            (.assignee, [TaskItem.me], "A"), (.assignee, [TaskField.none], "BDEF"), (.assignee, ["/work"], "C"),
            (.cycle, [sprint.id.uuidString], "AD"), (.milestone, [beta.id.uuidString], "B"), (.milestone, [TaskField.none], "ACDEF"),
            (.blocked, ["yes"], "D"), (.blocked, ["no"], "ABCEF"), (.agent, ["yes"], "B"), (.agent, ["no"], "ACDEF"),
        ]
        for (field, values, expected) in cases where one(field, values) != expected { return "filter \(field) \(values): \(one(field, values))" }
        var both = TaskFilters()
        both[.status] = ["ready", "backlog"]
        both[.label] = ["ui"]
        guard hits(both) == "AB" else { return "two filters combine with and" }
        both.toggle("ready", in: .status)
        guard both[.status] == ["backlog"], hits(both) == "B" else { return "toggle a value off" }
        both.toggle("backlog", in: .status)
        guard both.values["status"] == nil, hits(both) == "AB" else { return "the last value off removes the filter" }
        guard hits(TaskFilters(values: ["status": [], "colour": ["red"]])) == "ABCDEF" else { return "an empty or unknown filter keeps all" }
        return nil
    }

    private static func viewCompleted() -> String? {
        var p = viewProject()
        let now = viewClock.addingTimeInterval(30 * 86_400)
        p.tasks[4].activity = [TaskActivity(date: now.addingTimeInterval(-2 * 3_600), who: "you", what: "moved from Review to Done")]
        p.tasks[5].updatedAt = now.addingTimeInterval(-3 * 86_400)  // canceled with no history: its last change counts
        var g = TaskItem(title: "G", status: .done)
        g.activity = [TaskActivity(date: now.addingTimeInterval(-10 * 86_400), who: "you", what: "moved from In dev to Done"),
                      TaskActivity(date: now.addingTimeInterval(-3_600), who: "you", what: "commented", comment: "later")]
        g.updatedAt = now.addingTimeInterval(-3_600)
        p.tasks.append(g)
        func closed(_ c: TaskCompleted) -> String { p.tasks.filter { $0.status.isClosed && c.shows($0, now: now) }.map(\.title).joined() }
        guard closed(.none) == "", closed(.day) == "E", closed(.week) == "EF", closed(.all) == "EFG" else { return "completed window: \(closed(.week))" }
        var o = TaskViewOptions()
        o.completed = .day
        o.showEmptyGroups = false
        guard shown(p.arranged(TaskFilters(), options: o, now: now)) == ["Backlog: B", "Ready: AC", "In dev: D", "Done: E"] else { return "completed window on the board" }
        return nil
    }

    private static func viewFiles() -> String? {
        var p = viewProject()
        var o = TaskViewOptions()
        o.layout = .list; o.group = .label; o.subgroup = .priority; o.order = .due; o.showEmptyGroups = false; o.completed = .week; o.showCanceled = true
        o.toggle(.description)
        guard !o.shown.contains(.description), o.shown.count == TaskProperty.allCases.count - 1 else { return "toggle a property" }
        let mine = SavedTaskView(name: "Mine", filters: TaskFilters(values: ["assignee": [TaskItem.me], "label": ["ui"]]), options: o)
        p.taskViews = [mine]
        p.taskBoard = TaskBoardState(view: mine.id, filters: TaskFilters(values: ["status": ["ready"]]), options: o)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let data = try? enc.encode([p]), let back = try? dec.decode([Project].self, from: data) else { return "saved views do not encode" }
        guard back.first?.taskViews == [mine], back.first?.taskBoard == p.taskBoard, back.first == p else { return "saved views round trip" }
        guard (try? enc.encode([back[0]])) == data else { return "the file changes when saved again" }
        let old = #"[{"id":"0A000000-0000-4000-8000-000000000009","name":"Old","path":"/nonexistent/old","tasks":[{"title":"T","status":"ready"}],"decisions":[]}]"#
        guard let o2 = try? dec.decode([Project].self, from: Data(old.utf8)).first, o2.taskViews == nil, o2.taskBoard == nil, o2.tasks.count == 1,
              o2.board == TaskBoardState(), o2.board.options.layout == .board, o2.board.options.group == .status else { return "an older projects.json" }
        let odd = #"{"layout":"grid","group":"status","subgroup":"team","shown":["id","bogus"],"showEmptyGroups":false}"#
        guard let opts = try? dec.decode(TaskViewOptions.self, from: Data(odd.utf8)), opts.layout == .board, opts.subgroup == nil, opts.shown == [.id],
              !opts.showEmptyGroups, opts.order == .manual else { return "display options with unknown values" }
        guard SavedTaskView.builtIn.map(\.name) == ["All", "Active", "Backlog", "My tasks", "Agent tasks", "Needs triage"],
              Set(SavedTaskView.builtIn.map(\.id)).count == 6, SavedTaskView.builtIn.allSatisfy(\.isBuiltIn), !mine.isBuiltIn else { return "built-in views" }
        let q = viewProject()
        func view(_ name: String) -> String {
            let v = SavedTaskView.builtIn.first { $0.name == name }!
            return q.tasks.filter { v.filters.matches($0, in: q.tasks) }.map(\.title).joined()
        }
        guard view("All") == "ABCDEF", view("Active") == "ACD", view("Backlog") == "B", view("My tasks") == "A", view("Agent tasks") == "B",
              view("Needs triage") == "" else { return "what the built-in views keep" }
        return nil
    }

    @MainActor private static func viewKeys() -> String? {
        let expected = ["tasks.new": "c", "tasks.open": "return", "tasks.peek": "space", "tasks.back": "escape", "tasks.down": "j", "tasks.up": "k",
                        "tasks.left": "left", "tasks.right": "right", "tasks.select": "x", "tasks.extendDown": "shift+down", "tasks.extendUp": "shift+up",
                        "tasks.extendLeft": "shift+left", "tasks.extendRight": "shift+right", "tasks.selectAll": "cmd+a", "tasks.status": "s",
                        "tasks.priority": "p", "tasks.labels": "l", "tasks.assignee": "a", "tasks.estimate": "e", "tasks.dueDate": "shift+d",
                        "tasks.delete": "cmd+delete", "tasks.copyId": "cmd+.", "tasks.copyBranch": "shift+cmd+.", "tasks.actions": "cmd+k",
                        "tasks.search": "/", "tasks.addFilter": "f"]
        let r = CommandRegistry()
        var on = true
        r.replace(source: TaskKeys.source, with: TaskKeys.commands(enabled: { _ in on }, run: { _ in }))
        guard r.commands.count == TaskKeys.table.count, Set(r.commands.map(\.id)).count == r.commands.count else { return "duplicate task commands" }
        for (id, keys) in expected {
            guard let c = r.command(id), c.source == "tasks", c.group == "Tasks", c.shortcut?.text == keys,
                  TaskKeys.command(for: c.shortcut!, at: .init(), in: r.commands, overrides: [:])?.id == id else { return "\(id) and its key \(keys)" }
        }
        guard CommandRegistry.filter("", in: r.commands, recent: []).count == r.commands.count else { return "not all in the palette" }
        func press(_ key: String, _ m: NSEvent.ModifierFlags = [], _ o: [String: String] = [:], at place: TaskKeys.Place = .init()) -> String? {
            TaskKeys.shortcut(key: key, modifiers: m).flatMap { TaskKeys.command(for: $0, at: place, in: r.commands, overrides: o)?.id }
        }
        let presses: [(String, NSEvent.ModifierFlags, String?)] = [
            ("c", [], "tasks.new"), ("d", [.shift], "tasks.dueDate"), ("d", [], nil), ("q", [], nil), ("\r", [], "tasks.open"), (" ", [], "tasks.peek"),
            ("\u{1B}", [], "tasks.back"), ("\u{F701}", [.function, .numericPad], "tasks.down"), ("\u{F700}", [.function, .numericPad], "tasks.up"),
            ("\u{F701}", [.shift, .function, .numericPad], "tasks.extendDown"), ("\u{7F}", [.command], "tasks.delete"), ("\u{7F}", [], nil),
            (".", [.command], "tasks.copyId"), (".", [.command, .shift], "tasks.copyBranch"), ("f", [.command], "tasks.search"), ("/", [], "tasks.search"),
            ("f", [], "tasks.addFilter"), ("a", [], "tasks.assignee"), ("a", [.command], "tasks.selectAll"), ("k", [.command], "tasks.actions"),
            ("\u{F703}", [.command, .option, .function], "tasks.moveRight"), ("j", [.control], nil),
        ]
        for (key, mods, id) in presses where press(key, mods) != id { return "the press \(key.unicodeScalars.map { $0.value }) \(mods.rawValue) ran \(press(key, mods) ?? "nothing")" }
        for place in [TaskKeys.Place(tasksShown: false), .init(mainKeyWindow: false), .init(sheet: true), .init(palette: true), .init(typing: true)]
        where press("c", [], at: place) != nil || press("k", [.command], at: place) != nil { return "a key acted where it may not: \(place)" }
        guard press("n", [], ["tasks.new": "n"]) == "tasks.new", press("c", [], ["tasks.new": "n"]) == nil, press("c", [], ["tasks.new": ""]) == nil,
              press("j", [], ["tasks.down": "alt+j"]) == nil, press("j", [.option], ["tasks.down": "alt+j"]) == "tasks.down",
              press("\u{F701}", [], ["tasks.down": "alt+j"]) == "tasks.down" else { return "rebound keys" }
        on = false
        guard press("c") == nil, press("\u{F701}") == nil else { return "a disabled command ran" }
        on = true
        for k in ["cmd+k", "cmd+a", "cmd+.", "cmd+delete"] where ShortcutOverrides.command(for: Shortcut(k)!, in: r, menuBar: []) != nil {
            return "the menu-less key handling took \(k) from the board"
        }
        guard Shortcut("c") == nil, Shortcut.allowingBareKey("shift+d")?.display == "⇧D", Shortcut.allowingBareKey("space")?.display == "Space",
              Shortcut.allowingBareKey("alt+c")?.text == "alt+c", Shortcut.allowingBareKey("shift+shift+d") == nil, Shortcut.allowingBareKey("") == nil,
              Shortcut.allowingBareKey("cmd+shift") == nil else { return "bare keys" }
        return nil
    }

    private static func viewRules() -> String? {
        var p = viewProject()
        p.tasks[0].title = "Fix the Login page — café!"
        guard p.branchName(p.tasks[0]) == "vie-1-fix-the-login-page-cafe", p.branchName(p.tasks[2]) == "vie-3-c" else { return "branch name \(p.branchName(p.tasks[0]))" }
        var tasks = p.tasks
        tasks.place([tasks[3].id], before: tasks[1].id)
        guard tasks.count == 6, tasks.dropFirst().map(\.title).joined() == "DBCEF", tasks[1].status == .dev else { return "place keeps the status" }
        var t = TaskItem(title: "x")
        TaskField.label.apply("ui", to: &t); TaskField.label.apply("ui", to: &t)
        TaskField.assignee.apply(TaskItem.me, to: &t); TaskField.cycle.apply(sprint.id.uuidString, to: &t); TaskField.priority.apply("high", to: &t)
        guard t.labels == ["ui"], t.assignee == TaskItem.me, t.cycle == sprint.id, t.priority == .high else { return "values given" }
        TaskField.label.apply(TaskField.none, to: &t); TaskField.assignee.apply(TaskField.none, to: &t); TaskField.cycle.apply(TaskField.none, to: &t)
        guard t.labels.isEmpty, t.assignee == nil, t.cycle == nil else { return "values cleared" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let wednesday = cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 15))!
        let days = TaskDue.presets(now: wednesday, calendar: cal).map { cal.component(.day, from: $0.date) }
        guard days == [16, 17, 18, 23, 30, 16], TaskDue.presets(now: wednesday, calendar: cal)[5].date > wednesday else { return "due presets \(days)" }
        let typed = TaskDue.parse("2027-01-05").map { Calendar.current.dateComponents([.year, .month, .day], from: $0) }
        guard typed?.year == 2027, typed?.month == 1, typed?.day == 5, TaskDue.parse("") == nil, TaskDue.parse("nothing here") == nil else { return "typed due date" }
        return nil
    }
}
