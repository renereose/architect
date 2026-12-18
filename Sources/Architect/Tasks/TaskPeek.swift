import SwiftUI

/// A look at a task without leaving the board (Space): id, fields, what blocks it, sub-tasks and the description.
struct TaskPeek: View {
    let project: Project
    let task: TaskItem

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                Text(project.ref(task)).font(.mono(.caption)).foregroundStyle(Theme.secondary)
                Text(task.status.title).font(.ui(.caption)).foregroundStyle(Theme.secondary)
                if task.priority != .none { Image(systemName: "flag.fill").font(.ui(.tiny)).foregroundStyle(TaskCard.color(task.priority)) }
                Spacer()
                if let e = task.estimate { Text("\(e) pt").font(.ui(.caption)).foregroundStyle(Theme.secondary) }
                if let d = task.dueDate { Text("Due " + d.formatted(.dateTime.month(.abbreviated).day())).font(.ui(.caption)).foregroundStyle(Theme.secondary) }
            }
            Text(task.title).font(.ui(.title, .semibold)).foregroundStyle(Theme.primary)
            if task.assignee != nil { Text("Assigned to " + TaskItem.assigneeTitle(task.assignee)).font(.ui(.caption)).foregroundStyle(Theme.secondary) }
            let blockers = project.tasks.openBlockers(of: task.id)
            if !blockers.isEmpty {
                Text("Blocked by " + blockers.map(project.ref).joined(separator: ", ")).font(.ui(.caption)).foregroundStyle(Theme.error)
            }
            if let p = project.tasks.progress(of: task.id) {
                Text("Sub-tasks \(p.done)/\(p.total)").font(.ui(.caption)).foregroundStyle(Theme.secondary)
            }
            if let detail = task.detail {
                ScrollView {
                    Text(TaskText.markdown(detail)).font(.ui(.body)).foregroundStyle(Theme.terminalText)
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                .frame(maxHeight: 260)
            }
            Text("Return opens it, Space or Esc closes this.").font(.ui(.tiny)).foregroundStyle(Theme.secondary)
        }
        .padding(Space.l).frame(width: 400)
    }
}
