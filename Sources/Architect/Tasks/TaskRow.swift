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
        HStack(spacing: 10) {
            if shown.contains(.priority) {
                Image(systemName: task.priority == .none ? "minus" : "flag.fill").font(.system(size: 10))
                    .foregroundStyle(TaskCard.color(task.priority)).frame(width: 14).help(task.priority.title).accessibilityLabel(task.priority.title)
            }
            if shown.contains(.id) {
                Text(ref).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary).lineLimit(1).frame(width: 64, alignment: .leading)
            }
            Image(systemName: "circle.fill").font(.system(size: 7)).foregroundStyle(task.status.tint).help(task.status.title).accessibilityLabel(task.status.title)
            Text(task.title).font(.system(size: 13)).foregroundStyle(task.status == .canceled ? Theme.secondary : Theme.primary)
                .strikethrough(task.status == .canceled).lineLimit(1)
            if blocked {
                Image(systemName: "nosign").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.error).help("Blocked").accessibilityLabel("Blocked")
            }
            Spacer(minLength: 8)
            if shown.contains(.labels) {
                ForEach(task.labels.prefix(3), id: \.self) { label in
                    Text(label).font(.system(size: 10)).foregroundStyle(Theme.secondary).lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 1.5).background(Theme.selected, in: Capsule())
                }
            }
            if shown.contains(.subtasks), let progress { small("checklist", "\(progress.done)/\(progress.total)", help: "Sub-tasks done") }
            if shown.contains(.estimate), let e = task.estimate { small("circle.dotted", "\(e)", help: "\(e) point\(e == 1 ? "" : "s")") }
            if shown.contains(.dueDate), let d = task.dueDate {
                let overdue = (task.daysUntilDue() ?? 0) < 0 && !task.status.isClosed
                small("calendar", d.formatted(.dateTime.month(.abbreviated).day()), help: overdue ? "Overdue" : "Due", tint: overdue ? Theme.error : Theme.secondary)
            }
            if shown.contains(.assignee) {
                Text(task.assignee.map(TaskItem.assigneeTitle) ?? "").font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                    .frame(width: 90, alignment: .trailing).help("Assignee")
            }
        }
        .padding(.horizontal, 10).frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Theme.selected : .clear))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? Theme.focus : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
    }

    private func small(_ icon: String, _ text: String, help: String, tint: Color = Theme.secondary) -> some View {
        HStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 9))
            Text(text).font(.system(size: 10.5)).lineLimit(1)
        }
        .foregroundStyle(tint).help(help).accessibilityElement(children: .combine).accessibilityLabel("\(help): \(text)")
    }
}
