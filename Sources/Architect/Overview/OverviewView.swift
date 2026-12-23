import SwiftUI

/// The Overview tab: what waits for the owner, what the agents are doing, what changed and what runs.
/// Everything here is read from what the other tabs use, and every row opens the tab it came from.
struct OverviewView: View {
    @EnvironmentObject private var runs: RunsModel
    @EnvironmentObject private var terminals: Terminals
    @EnvironmentObject private var code: CodeModel
    @EnvironmentObject private var browser: BrowserModel
    @Binding var project: Project
    @Binding var tab: ProjectTab
    @State private var now: Snapshot?

    private struct Snapshot {
        var sessions: [Run] = []
        var marks = Marks()
        var git: Git.Recent?
        var cards: [RuntimeCard] = []
    }

    var body: some View {
        let limited = Remote.shared.computer(of: project.id)?.limited == true  // then it tells nothing of these two
        let cards = OverviewCardEntry.registry.shown(in: project.id).filter { ($0.project == nil || $0.project == project.id) && !(limited && ["agents", "running"].contains($0.id)) }
        // The left cards and the right ones in turn, so two columns read as before and more columns stay balanced.
        let left = cards.filter { $0.column == 0 }, right = cards.filter { $0.column != 0 }
        let order = (0..<max(left.count, right.count)).flatMap { i in [left.indices.contains(i) ? left[i] : nil, right.indices.contains(i) ? right[i] : nil] }.compactMap { $0 }
        ScrollView {
            OverviewColumns(spacing: Space.l) {
                ForEach(order) { $0.view(self) }
            }
            .padding(Space.xl)
            .animation(Motion.slow, value: order.map(\.id))
        }
        .task(id: project.activePath) {
            now = nil
            let root = project.activePath, roots = Array(Set([project.path, root]))
            while !Task.isCancelled {
                let sessions = await runs.recent(project), mine = terminals.sessions(of: project.id)
                let found = await Task.detached { Far.sure {
                    Snapshot(sessions: sessions, marks: CodeFiles.marks(in: root), git: Git.recent(in: root),
                             cards: RuntimeScan.snapshot(roots: roots, sessions: mine))
                } }.value
                if Task.isCancelled { return }
                guard let next = found else { await pollPause(4); continue }
                now = next
                // ponytail: re-parses a live transcript on every tick; tail it if sessions get big enough to notice
                await pollPause(4)
            }
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(now == nil ? "Loading…" : text).font(.ui(.body)).foregroundStyle(Theme.secondary)
            .padding(.horizontal, Space.m).padding(.bottom, Space.m).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "and 12 more", when a list was cut to `shown`.
    @ViewBuilder private func more(_ total: Int, _ shown: Int, _ to: ProjectTab) -> some View {
        if total > shown { OverviewRow(icon: "ellipsis", tint: Theme.secondary, title: "\(total - shown) more") { tab = to } }
    }

    // MARK: left column

    var waiting: some View {
        let decisions = project.decisions.filter { $0.status == .proposed }
        let review = project.tasks.filter { $0.status == .review }
        let inbox = project.tasks.filter { $0.status == .inbox }
        return OverviewCard(title: "Needs you", count: decisions.count + review.count + inbox.count, open: { tab = decisions.isEmpty ? .tasks : .decisions }) {
            if decisions.isEmpty, review.isEmpty, inbox.isEmpty {
                Text("Nothing is waiting for you.").font(.ui(.body)).foregroundStyle(Theme.secondary).padding(.horizontal, Space.m).padding(.bottom, Space.m)
            }
            ForEach(decisions.prefix(5)) { d in
                OverviewRow(icon: "signpost.right.fill", tint: Theme.accent, title: d.title, detail: d.rationale, note: "Decide") { tab = .decisions }
            }
            more(decisions.count, 5, .decisions)
            ForEach(review.prefix(5)) { t in
                OverviewRow(icon: "eye.fill", tint: Theme.purple, title: t.title, note: "Review") { tab = .tasks }
            }
            more(review.count, 5, .tasks)
            ForEach(inbox.prefix(5)) { t in
                OverviewRow(icon: "tray.and.arrow.down.fill", tint: Theme.blue, title: t.title, note: "New from an agent") { tab = .tasks }
            }
            more(inbox.count, 5, .tasks)
        }
    }

    var agents: some View {
        let sessions = now?.sessions ?? []
        let working = sessions.flatMap { [$0.main] + $0.agents }.filter { !$0.finished }.count
        return OverviewCard(title: working == 0 ? "Agents" : "Agents working", count: working, open: { tab = .runs }) {
            if sessions.isEmpty { quiet("No Claude session in this project yet.") }
            ForEach(sessions) { run in
                agent(run.main, title: run.title, run)
                ForEach(run.agents.filter { !$0.finished }) { agent($0, title: $0.name, run).padding(.leading, Space.xxl) }
            }
        }
    }

    private func agent(_ a: AgentRun, title: String, _ run: Run) -> some View {
        let since = a.finished ? (a.ended ?? run.modified).formatted(.relative(presentation: .named))
            : a.started.map { "started " + RunsScan.duration(Date().timeIntervalSince($0)) + " ago" } ?? ""
        let done = a.id == run.main.id && !run.agents.isEmpty ? "\(run.agents.count) subagent\(run.agents.count == 1 ? "" : "s")" : ""
        let facts = [a.model.isEmpty ? "" : RunsScan.modelName(a.model), RunsScan.tokens(a.shown) + " tokens", done]
        return OverviewRow(icon: a.finished ? "circle" : "circle.fill", tint: a.finished ? Theme.secondary : Theme.green, title: title,
                           detail: ((a.finished || a.doing.isEmpty ? [] : [a.doing]) + facts.filter { !$0.isEmpty }).joined(separator: " · "),
                           note: since) {
            runs.selected[project.id] = run.file
            tab = .runs
        }
    }

    var inDev: some View {
        let dev = project.tasks.filter { $0.status == .dev }, ready = project.tasks.filter { $0.status == .ready }
        let done = project.tasks.filter { $0.status == .done }.count
        return OverviewCard(title: "Tasks", count: project.openTaskCount, open: { tab = .tasks }) {
            if let c = project.activeCycle(now: Date()) {
                let p = CycleProgress(of: project.tasks(inCycle: c.id)), left = project.daysLeft(c, now: Date())
                ProgressView(value: p.fraction) {
                    Text("\(c.name) · \(p.done) of \(p.total) done" + (left.map { " · \($0) day\($0 == 1 ? "" : "s") left" } ?? ""))
                        .font(.ui(.caption)).foregroundStyle(Theme.secondary)
                }
                .tint(Theme.accent).padding(.horizontal, Space.m).padding(.bottom, Space.s)
            }
            if project.tasks.isEmpty {
                Text("No tasks yet.").font(.ui(.body)).foregroundStyle(Theme.secondary).padding(.horizontal, Space.m).padding(.bottom, Space.m)
            } else {
                ProgressView(value: Double(done), total: Double(project.tasks.count)) {
                    Text("\(done) of \(project.tasks.count) done · \(ready.count) ready to start").font(.ui(.caption)).foregroundStyle(Theme.secondary)
                }
                .tint(Theme.green).padding(.horizontal, Space.m).padding(.bottom, Space.s)
            }
            ForEach(dev.prefix(5)) { t in
                OverviewRow(icon: "hammer.fill", tint: Theme.accent, title: t.title, note: "In dev") { tab = .tasks }
            }
            more(dev.count, 5, .tasks)
        }
    }

    // MARK: right column

    var changes: some View {
        let files = (now?.marks.files ?? [:]).sorted { $0.key < $1.key }
        let git = now?.git
        let sync = [git.map { $0.ahead > 0 ? "\($0.ahead) to push" : "" }, git.map { $0.behind > 0 ? "\($0.behind) to pull" : "" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return OverviewCard(title: "Uncommitted changes", count: files.count, open: { code.changes.reveal(files.first?.key ?? ""); tab = .code }) {
            if files.isEmpty { quiet(git == nil ? "Not a git repository." : "Everything is committed.") }
            ForEach(files.prefix(8), id: \.key) { path, mark in
                let gone = mark == .deleted
                OverviewRow(icon: gone ? "minus.circle" : mark == .modified ? "pencil" : "plus.circle", tint: mark.color, title: path, note: gone ? "Deleted" : "") {
                    code.changes.reveal(path)  // the Changes panel, with this file's diff
                    tab = .code
                }
            }
            more(files.count, 8, .code)
            if !sync.isEmpty { quiet(sync) }
        }
    }

    var running: some View {
        let cards = (now?.cards ?? []).filter { $0.origin != .stopped && $0.name != "claude" }  // Claude is in the agents card
        return OverviewCard(title: "Running", count: cards.count, open: { tab = .runtime }) {
            if cards.isEmpty { quiet("No servers or containers are running.") }
            ForEach(cards.prefix(6)) { c in
                let port = c.ports.first
                OverviewRow(icon: c.origin == .docker ? "shippingbox.fill" : "bolt.fill", tint: c.origin == .docker ? Theme.blue : Theme.accent,
                            title: c.name, detail: c.command, note: port.map { "Open :" + String($0) } ?? c.origin.rawValue) {
                    if let port { browser.show(port: port, in: project.id); tab = .browser } else { tab = .runtime }
                }
            }
            more(cards.count, 6, .runtime)
        }
    }

    @ViewBuilder var commits: some View {
        if let list = now?.git?.commits, !list.isEmpty {
            OverviewCard(title: "Latest commits", count: 0) {
                ForEach(list, id: \.hash) { c in
                    OverviewRow(icon: "smallcircle.filled.circle", tint: Theme.secondary, title: c.subject, detail: c.hash + " · " + c.author, note: c.when) {
                        Toast.shared.copy(c.hash, "Copied \(c.hash)")
                    }
                    .help("Copy \(c.hash)")
                }
            }
        }
    }
}

/// One card of the Overview: the built-in ones, then those of the plugins that are on (PluginManager.apply).
struct OverviewCardEntry: Identifiable {
    let id: String
    /// 0 left, 1 right.
    let column: Int
    /// Set for a project's plugin: its card shows in that project only.
    var project: UUID?
    let view: @MainActor (OverviewView) -> AnyView

    @MainActor static let registry = Mounted<OverviewCardEntry>([
        OverviewCardEntry(id: "waiting", column: 0) { AnyView($0.waiting) },
        OverviewCardEntry(id: "agents", column: 0) { AnyView($0.agents) },
        OverviewCardEntry(id: "inDev", column: 0) { AnyView($0.inDev) },
        OverviewCardEntry(id: "changes", column: 1) { AnyView($0.changes) },
        OverviewCardEntry(id: "running", column: 1) { AnyView($0.running) },
        OverviewCardEntry(id: "commits", column: 1) { AnyView($0.commits) },
    ])
}
