import SwiftUI

/// One cycle: its goal and dates, scope and completed over time, its tasks by status, and its record once it ended.
struct CyclePage: View {
    @Binding var project: Project
    let cycleID: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 12) {
            if let c = project.cycle(cycleID) {
                let tasks = project.tasks(inCycle: c.id), progress = CycleProgress(of: tasks)
                HStack {
                    Text(c.name).font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Button("Done") { dismiss() }.buttonStyle(ArchButton(primary: true)).keyboardShortcut(.defaultAction)
                }
                if let g = c.goal { Text(g).font(.system(size: 12)).foregroundStyle(Theme.terminalText) }
                if let s = c.start, let e = c.end {
                    Text(s.formatted(.dateTime.month(.abbreviated).day()) + " to " + e.formatted(.dateTime.month(.abbreviated).day().year())
                         + (project.daysLeft(c, now: now).map { " · \($0) day\($0 == 1 ? "" : "s") left" } ?? ""))
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
                Text("\(progress.done) of \(progress.total) done" + (progress.totalPoints > 0 ? " · \(progress.donePoints) of \(progress.totalPoints) points" : ""))
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                CycleChart(points: project.points(of: c, now: now)).frame(height: 160)
                if let r = c.record { record(r) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(TaskStatus.allCases) { status in
                            let group = tasks.filter { $0.status == status }
                            if !group.isEmpty {
                                Text("\(status.title) · \(group.count)").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                                ForEach(group) { t in
                                    HStack(spacing: 6) {
                                        Text(project.ref(t)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary)
                                        Text(t.title).font(.system(size: 12)).lineLimit(1).strikethrough(status == .canceled)
                                        if project.tasks.isBlocked(t.id) { Image(systemName: "nosign").font(.system(size: 10)).foregroundStyle(Theme.error) }
                                        Spacer()
                                        if let e = t.estimate { Text("\(e)").font(.system(size: 11)).foregroundStyle(Theme.secondary) }
                                    }
                                }
                            }
                        }
                        if tasks.isEmpty { Text("No tasks in this cycle.").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("This cycle was deleted.").foregroundStyle(Theme.secondary)
                Button("Close") { dismiss() }.buttonStyle(ArchButton())
            }
        }
        .padding(18).frame(width: 560, height: 560)
    }

    private func record(_ r: CycleRecord) -> some View {
        HStack(spacing: 16) {
            ForEach([("Planned", r.planned), ("Added later", r.added), ("Completed", r.completed), ("Rolled over", r.rolledOver)], id: \.0) { name, n in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(n)").font(.system(size: 16, weight: .semibold))
                    Text(name).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
            }
            Spacer()
        }
        .padding(10).background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
    }
}
