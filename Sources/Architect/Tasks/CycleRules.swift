import Foundation

/// How much of a set of tasks is done, by count and by estimate. Canceled tasks are left out.
struct CycleProgress: Equatable {
    var done = 0, total = 0, donePoints = 0, totalPoints = 0

    init(of tasks: [TaskItem]) {
        for t in tasks where t.status != .canceled {
            total += 1; totalPoints += t.estimate ?? 0
            if t.status == .done { done += 1; donePoints += t.estimate ?? 0 }
        }
    }

    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
    var pointsFraction: Double { totalPoints == 0 ? 0 : Double(donePoints) / Double(totalPoints) }
}

/// One day of a cycle's chart.
struct CyclePoint: Equatable {
    var day: Date
    var scope: Int
    var completed: Int
}

/// Cycles and milestones as pure functions with the clock passed in, so the self-test covers them. Modeled on Linear:
/// the active cycle is the first that is not finished; at a dated cycle's end its unfinished tasks roll over.
extension Project {
    var cycleList: [Cycle] { cycles ?? [] }
    func cycle(_ id: UUID?) -> Cycle? { id.flatMap { id in cycleList.first { $0.id == id } } }
    func milestone(_ id: UUID?) -> Milestone? { id.flatMap { id in (milestones ?? []).first { $0.id == id } } }
    func cycle(named name: String) -> Cycle? { cycleList.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    func milestone(named name: String) -> Milestone? { (milestones ?? []).first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    func tasks(inCycle id: UUID) -> [TaskItem] { tasks.filter { $0.cycle == id } }
    func tasks(inMilestone id: UUID) -> [TaskItem] { tasks.filter { $0.milestone == id } }

    /// The first moment after the end day.
    private func after(_ c: Cycle, _ cal: Calendar) -> Date? {
        c.end.flatMap { cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: $0)) }
    }

    /// A dated cycle is finished once its end day has passed; an undated one when it has tasks and all are closed.
    func isFinished(_ c: Cycle, now: Date, calendar: Calendar = .current) -> Bool {
        if c.record != nil { return true }
        if c.isDated, let over = after(c, calendar) { return now >= over }
        let ts = tasks(inCycle: c.id)
        return !ts.isEmpty && ts.allSatisfy { $0.status.isClosed }
    }

    func activeCycle(now: Date, calendar: Calendar = .current) -> Cycle? {
        cycleList.first { !isFinished($0, now: now, calendar: calendar) }
    }

    /// Whole days left in a dated cycle that has started, counting today; nil otherwise.
    func daysLeft(_ c: Cycle, now: Date, calendar: Calendar = .current) -> Int? {
        guard let s = c.start, let e = c.end, calendar.startOfDay(for: s) <= now else { return nil }
        let d = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: e)).day ?? 0
        return Swift.max(0, d + 1)
    }

    /// What "Start cycle" sends: every Ready task of the cycle that no open task blocks.
    func startable(in c: Cycle) -> [TaskItem] {
        tasks(inCycle: c.id).filter { $0.status == .ready && !tasks.isBlocked($0.id) }
    }

    /// Open tasks of the cycle that are still blocked.
    func blocked(in c: Cycle) -> [TaskItem] {
        tasks(inCycle: c.id).filter { !$0.status.isClosed && tasks.isBlocked($0.id) }
    }

    // MARK: changes

    mutating func deleteCycle(_ id: UUID) {
        cycles?.removeAll { $0.id == id }
        for i in tasks.indices where tasks[i].cycle == id { tasks[i].cycle = nil }
    }

    mutating func deleteMilestone(_ id: UUID) {
        milestones?.removeAll { $0.id == id }
        for i in tasks.indices where tasks[i].milestone == id { tasks[i].milestone = nil }
    }

    // MARK: dated cycles, made and ended by the clock

    /// Rollover, then creation: what the store runs at launch and when the day changes. True when anything changed.
    @discardableResult
    mutating func applyCycles(now: Date, calendar: Calendar = .current) -> Bool {
        let before = self
        addUpcomingCycles(now: now, calendar: calendar)
        endCycles(now: now, calendar: calendar)
        addUpcomingCycles(now: now, calendar: calendar)
        return self != before
    }

    private func nextName() -> String {
        var n = cycleList.count + 1
        while cycleList.contains(where: { $0.name == "Cycle \(n)" }) { n += 1 }
        return "Cycle \(n)"
    }

    /// The start of the day the next dated cycle starts: right after the last dated one plus the cooldown, or, with
    /// none or when that is long past, the latest start weekday on or before today.
    private func nextStart(now: Date, calendar cal: Calendar) -> Date {
        let s = cycleSettings ?? CycleSettings()
        let today = cal.startOfDay(for: now)
        if let last = cycleList.last(where: { $0.isDated }), let over = after(last, cal),
           let next = cal.date(byAdding: .day, value: s.cooldown, to: over), cal.date(byAdding: .day, value: s.length * 7, to: next)! > today {
            return next
        }
        let back = (cal.component(.weekday, from: today) - s.weekday + 7) % 7
        return cal.date(byAdding: .day, value: -back, to: today)!
    }

    @discardableResult
    private mutating func makeNextCycle(now: Date, calendar cal: Calendar) -> Cycle {
        let s = cycleSettings ?? CycleSettings()
        let start = nextStart(now: now, calendar: cal)
        let end = cal.date(byAdding: .day, value: s.length * 7 - 1, to: start)!
        let c = Cycle(name: nextName(), start: start, end: end)
        cycles = cycleList + [c]
        return c
    }

    /// Keeps `ahead` cycles that have not started, and one that is running or about to, made after the last dated one.
    /// Does nothing unless the project's settings ask for cycles ahead.
    mutating func addUpcomingCycles(now: Date, calendar cal: Calendar = .current) {
        guard (cycleSettings?.upcoming ?? 0) > 0 else { return }
        for _ in 0..<12 {
            let live = cycleList.filter { $0.isDated && !isFinished($0, now: now, calendar: cal) }
            let upcoming = live.filter { cal.startOfDay(for: $0.start!) > now }.count
            guard live.isEmpty || upcoming < cycleSettings!.upcoming else { return }
            makeNextCycle(now: now, calendar: cal)
        }
    }

    /// At the end of each dated cycle: unfinished tasks move to the next cycle (made if there is none) and the cycle
    /// keeps its record. Also takes the start snapshot of cycles that have started. In order, so a cycle that was
    /// missed while the app was closed hands its tasks on through the ones after it.
    mutating func endCycles(now: Date, calendar cal: Calendar = .current) {
        var i = 0
        while i < cycleList.count {
            defer { i += 1 }
            let c = cycleList[i]
            guard c.isDated, c.record == nil, cal.startOfDay(for: c.start!) <= now else { continue }
            let members = tasks(inCycle: c.id)
            if c.startIDs == nil { cycles![i].startIDs = members.map(\.id) }
            guard let over = after(c, cal), now >= over else { continue }
            let open = members.filter { !$0.status.isClosed }
            let planned = cycles![i].startIDs ?? members.map(\.id)
            var next = cycleList[(i + 1)...].first { $0.record == nil && ($0.isDated || !isFinished($0, now: now, calendar: cal)) }
            if next == nil && !open.isEmpty { next = makeNextCycle(now: now, calendar: cal) }
            let moved = Set(open.map(\.id))
            if let next { for k in tasks.indices where moved.contains(tasks[k].id) { tasks[k].cycle = next.id } }
            cycles![i].record = CycleRecord(ended: over, planned: planned.count,
                                            added: c.startIDs == nil ? 0 : members.filter { !planned.contains($0.id) }.count,
                                            completed: members.filter { $0.status == .done }.count,
                                            rolledOver: next == nil ? 0 : open.count)
        }
    }

    /// With the setting on, a task taken out of "From agents" with no cycle goes into the active one. `old` is the
    /// project before the change.
    mutating func addAccepted(since old: Project?, now: Date) {
        guard cycleSettings?.addsAccepted == true, let old, let active = activeCycle(now: now)?.id else { return }
        let was = Dictionary(old.tasks.map { ($0.id, $0.status) }, uniquingKeysWith: { a, _ in a })
        for i in tasks.indices where was[tasks[i].id] == .inbox && tasks[i].status != .inbox && !tasks[i].status.isClosed && tasks[i].cycle == nil {
            tasks[i].cycle = active
        }
    }

    // MARK: the chart

    /// Scope and completed by day, from the start (or the first task) to today or the end. A task counts from the
    /// day it was put in the cycle and as completed from the day it moved to Done, both read from its activity.
    /// ponytail: by count, and only tasks still in the cycle, so an ended cycle's chart leaves out what rolled over.
    func points(of c: Cycle, now: Date, calendar cal: Calendar = .current) -> [CyclePoint] {
        let members = tasks(inCycle: c.id).filter { $0.status != .canceled }
        func joined(_ t: TaskItem) -> Date {
            Swift.max(t.createdAt, t.activity.last { $0.what == "changed the cycle" }?.date ?? t.createdAt)
        }
        func finished(_ t: TaskItem) -> Date? {
            t.status == .done ? (t.activity.last { $0.what.hasSuffix("to Done") }?.date ?? t.updatedAt) : nil
        }
        guard let first = c.start ?? members.map(joined).min() else { return [] }
        let from = cal.startOfDay(for: first), to = cal.startOfDay(for: Swift.min(c.end ?? now, now))
        guard from <= to else { return [] }
        let days = cal.dateComponents([.day], from: from, to: to).day ?? 0
        let step = Swift.max(1, (days + 119) / 120)
        return stride(from: 0, through: days, by: step).compactMap { d in
            guard let day = cal.date(byAdding: .day, value: d, to: from), let end = cal.date(byAdding: .day, value: 1, to: day) else { return nil }
            return CyclePoint(day: day, scope: members.filter { joined($0) < end }.count,
                              completed: members.filter { t in finished(t).map { $0 < end } ?? false }.count)
        }
    }
}
