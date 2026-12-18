import SwiftUI

/// A look at a task without leaving the board (Space): id, fields, what blocks it, sub-tasks and the description.
struct TaskPeek: View {
    let project: Project
    let task: TaskItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(project.ref(task)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary)
                Text(task.status.title).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                if task.priority != .none { Image(systemName: "flag.fill").font(.system(size: 10)).foregroundStyle(TaskCard.color(task.priority)) }
                Spacer()
                if let e = task.estimate { Text("\(e) pt").font(.system(size: 11)).foregroundStyle(Theme.secondary) }
                if let d = task.dueDate { Text("Due " + d.formatted(.dateTime.month(.abbreviated).day())).font(.system(size: 11)).foregroundStyle(Theme.secondary) }
            }
            Text(task.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.primary)
            if task.assignee != nil { Text("Assigned to " + TaskItem.assigneeTitle(task.assignee)).font(.system(size: 11)).foregroundStyle(Theme.secondary) }
            let blockers = project.tasks.openBlockers(of: task.id)
            if !blockers.isEmpty {
                Text("Blocked by " + blockers.map(project.ref).joined(separator: ", ")).font(.system(size: 11)).foregroundStyle(Theme.error)
            }
            if let p = project.tasks.progress(of: task.id) {
                Text("Sub-tasks \(p.done)/\(p.total)").font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
            if let detail = task.detail {
                ScrollView {
                    Text(TaskText.markdown(detail)).font(.system(size: 12)).foregroundStyle(Theme.terminalText)
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                .frame(maxHeight: 260)
            }
            Text("Return opens it, Space or Esc closes this.").font(.system(size: 10)).foregroundStyle(Theme.secondary)
        }
        .padding(14).frame(width: 400)
    }
}
