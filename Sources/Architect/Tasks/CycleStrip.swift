import SwiftUI

/// The cycle part of the board's top row: the active cycle with its progress, days left and blocked tasks, "Start
/// cycle", and a menu into the cycles and milestones sheets. Without an active cycle only the menu shows. Owns those
/// sheets, so the board mounts one view.
struct CycleStrip: View {
    @EnvironmentObject private var terminals: Terminals
    @Binding var project: Project
    @State private var sheet: Sheet?
    @State private var starting = false
    /// The name of the undated cycle that just finished, when the next one is offered.
    @State private var finishedName: String?

    enum Sheet: Identifiable {
        case cycles, milestones, page(UUID)
        var id: String { switch self { case .cycles: "cycles"; case .milestones: "milestones"; case .page(let i): i.uuidString } }
    }

    var body: some View {
        let now = Date(), active = project.activeCycle(now: now)
        HStack(spacing: Space.m) {
            if let c = active { current(c, now: now) }
            Menu {
                Button("Cycles…") { sheet = .cycles }
                Button("Milestones…") { sheet = .milestones }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath").font(.ui(.large)).frame(width: Height.small, height: Height.small)
            }
            .menuStyle(.button).buttonStyle(IconStyle()).menuIndicator(.hidden).fixedSize()
            .help(active == nil ? "No cycle running: plan cycles and milestones" : "Cycles and milestones").accessibilityLabel("Cycles and milestones")
        }
        .onChange(of: active?.id) { old, new in
            // The last task of an undated cycle closed: offer the one after it.
            guard let old, new != nil, let was = project.cycle(old), !was.isDated, project.isFinished(was, now: Date()) else { return }
            finishedName = was.name; starting = true
        }
        .confirmationDialog(startTitle(active), isPresented: Binding(get: { starting }, set: { if !$0 { starting = false; finishedName = nil } })) {
            if let c = active, !project.startable(in: c).isEmpty {
                Button("Start \(project.startable(in: c).count) Terminal\(project.startable(in: c).count == 1 ? "" : "s")") { startAll(c) }
            }
        } message: {
            Text(active.map { c in
                let n = project.startable(in: c).count
                return n == 0 ? "No Ready task here is free of blockers." : "\(n) terminal\(n == 1 ? "" : "s") will open, one per Ready task that nothing blocks, each with its own assignee setting."
            } ?? "")
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .cycles: CyclesSheet(project: $project, onOpen: { sheet = .page($0) })
            case .milestones: MilestonesSheet(project: $project)
            case .page(let id): CyclePage(project: $project, cycleID: id)
            }
        }
    }

    private func startTitle(_ active: Cycle?) -> String {
        guard let active else { return "" }
        return finishedName.map { "\($0) is done. Start \(active.name)?" } ?? "Start \(active.name)?"
    }

    private func current(_ c: Cycle, now: Date) -> some View {
        let progress = CycleProgress(of: project.tasks(inCycle: c.id))
        let blocked = project.blocked(in: c).count
        return HStack(spacing: Space.m) {
            Button { sheet = .page(c.id) } label: {
                Text(c.name).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
            }
            .buttonStyle(LinkStyle()).help("Open the cycle page")
            ProgressView(value: progress.fraction).tint(Theme.green).frame(width: 90)
            Text("\(progress.done)/\(progress.total)" + (progress.totalPoints > 0 ? " · \(progress.donePoints)/\(progress.totalPoints) pts" : ""))
                .font(.ui(.body)).foregroundStyle(Theme.secondary)
            if let left = project.daysLeft(c, now: now) {
                Text("\(left) day\(left == 1 ? "" : "s") left").font(.ui(.body)).foregroundStyle(left <= 1 ? Theme.orange : Theme.secondary)
            } else if let s = c.start, s > now {
                Text("starts " + s.formatted(.dateTime.month(.abbreviated).day())).font(.ui(.body)).foregroundStyle(Theme.secondary)
            }
            if blocked > 0 {
                Label("\(blocked) blocked", systemImage: "nosign").font(.ui(.body)).foregroundStyle(Theme.error)
            }
            Button("Start cycle") { starting = true }.buttonStyle(ArchButton(primary: true))
                .disabled(project.startable(in: c).isEmpty).help("Send every Ready task that nothing blocks to dev")
        }
    }

    /// Send to dev for each task, as the board does it: its own terminal, the task's assignee setting.
    private func startAll(_ c: Cycle) {
        let n = project.startable(in: c).count
        defer { if n > 0 { Toast.shared.show(n == 1 ? "Sent 1 task to dev" : "Sent \(n) tasks to dev", icon: "paperplane") } }
        for t in project.startable(in: c) {
            let with = t.sendWith ?? project.sendWith ?? ""
            guard let session = terminals.startClaude(in: project, prompt: "Task \(project.ref(t)): " + t.prompt, with: with, name: t.title, task: t.id) else { continue }
            project.tasks.set(t.id) {
                $0.status = .dev
                $0.session = TaskSession(id: session, name: SendWith.label(with))
                if $0.assignee == nil { $0.assignee = with }
            }
        }
    }
}
