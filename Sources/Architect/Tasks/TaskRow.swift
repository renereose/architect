import SwiftUI

/// One task in the list: priority, id, status, title, then labels, sub-tasks, estimate, due date and assignee, each
/// as the display options say.
struct TaskRow: View {
    let task: TaskItem
    let ref: String
    var blocked = false
    var progress: (done: Int, total: Int)?
    let selected: Bool
    var focused = false
    var shown = TaskProperty.allCases

    var body: some View {
        HStack(spacing: Space.m) {
            if shown.contains(.priority) {
                Image(systemName: task.priority == .none ? "minus" : "flag.fill").font(.ui(.tiny))
                    .foregroundStyle(TaskCard.color(task.priority)).frame(width: 14).help(task.priority.title).accessibilityLabel(task.priority.title)
            }
            if shown.contains(.id) {
                Text(ref).font(.mono(.caption)).foregroundStyle(Theme.secondary).lineLimit(1).frame(width: 64, alignment: .leading)
            }
            Image(systemName: "circle.fill").font(.ui(.glyph)).foregroundStyle(task.status.tint).help(task.status.title).accessibilityLabel(task.status.title)
            WordCutText(text: task.title).font(.ui(.large)).foregroundStyle(task.status == .canceled ? Theme.secondary : Theme.primary)
                .strikethrough(task.status == .canceled).layoutPriority(1)
            if blocked {
                Image(systemName: "nosign").font(.ui(.tiny, .semibold)).foregroundStyle(Theme.error).help("Blocked").accessibilityLabel("Blocked")
            }
            Spacer(minLength: 8)
            if shown.contains(.labels) {
                ForEach(task.labels.prefix(3), id: \.self) { label in
                    Text(label).font(.ui(.tiny)).foregroundStyle(Theme.secondary).lineLimit(1)
                        .padding(.horizontal, Space.s).padding(.vertical, Space.xxs).background(Theme.selected, in: Capsule())
                }
            }
            if shown.contains(.subtasks), let progress { small("checklist", "\(progress.done)/\(progress.total)", help: "Sub-tasks done") }
            if shown.contains(.estimate), let e = task.estimate { small("circle.dotted", "\(e)", help: "\(e) point\(e == 1 ? "" : "s")") }
            if shown.contains(.dueDate), let d = task.dueDate {
                let overdue = (task.daysUntilDue() ?? 0) < 0 && !task.status.isClosed
                small("calendar", d.formatted(.dateTime.month(.abbreviated).day()), help: overdue ? "Overdue" : "Due", tint: overdue ? Theme.error : Theme.secondary)
            }
            if shown.contains(.assignee) {
                Text(task.assignee.map(TaskItem.assigneeTitle) ?? "").font(.ui(.caption)).foregroundStyle(Theme.secondary).lineLimit(1)
                    .frame(width: 90, alignment: .trailing).help("Assignee")
            }
        }
        .padding(.horizontal, Space.m).frame(height: Height.row)
        .background(RoundedRectangle(cornerRadius: Radius.m).fill(selected ? Theme.selected : .clear))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(focused ? Theme.focus : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
    }

    private func small(_ icon: String, _ text: String, help: String, tint: Color = Theme.secondary) -> some View {
        HStack(spacing: Space.xxs) {
            Image(systemName: icon).font(.ui(.tiny))
            Text(text).font(.ui(.tiny)).lineLimit(1)
        }
        .foregroundStyle(tint).help(help).accessibilityElement(children: .combine).accessibilityLabel("\(help): \(text)")
    }
}
