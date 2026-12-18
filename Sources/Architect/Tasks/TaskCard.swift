import SwiftUI

/// One card on the board: id, priority, title, a markdown preview, and small marks instead of text lines: blocked,
/// sub-task progress, due date, estimate, labels.
struct TaskCard: View {
    let task: TaskItem
    /// "ARC-12".
    let ref: String
    var blocked = false
    var progress: (done: Int, total: Int)?
    let selected: Bool
    /// The card the arrow keys are on.
    var focused = false
    /// What it shows besides the title, from the display options.
    var shown = TaskProperty.allCases
    let onSend: () -> Void
    @State private var hover = false

    private var canSend: Bool { [.inbox, .backlog, .ready].contains(task.status) }

    /// A person for the user's own tasks, the Claude asterisk for agents, a globe for the rest.
    private var sourceMark: String {
        if task.source.hasPrefix("Added by") { return "person.fill" }
        return task.source.lowercased().contains("claude") ? "asterisk" : "globe"
    }

    static func color(_ p: TaskPriority) -> Color {
        switch p {
        case .none: Theme.secondary
        case .low: Theme.blue
        case .medium: Theme.yellow
        case .high: Theme.orange
        case .urgent: Theme.error
        }
    }

    /// Shown only within a week, or overdue.
    private var due: (text: String, overdue: Bool)? {
        guard let days = task.daysUntilDue(), days <= 7, !task.status.isClosed, let date = task.dueDate else { return nil }
        let text = days == 0 ? "Today" : days == 1 ? "Tomorrow" : days < 0 ? date.formatted(.dateTime.month(.abbreviated).day()) : date.formatted(.dateTime.weekday(.abbreviated))
        return (text, days < 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if shown.contains(.id) { Text(ref).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.secondary).lineLimit(1) }
                if blocked {
                    Image(systemName: "nosign").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.error)
                        .help("Blocked").accessibilityLabel("Blocked")
                }
                Spacer(minLength: 0)
                if task.status == .dev, let s = task.session {
                    Image(systemName: "terminal").font(.system(size: 10)).foregroundStyle(Theme.accent).help("Being worked on in \(s.name)")
                }
                if canSend && (hover || selected) {
                    Button(action: onSend) {
                        Image(systemName: "paperplane.fill").font(.system(size: 10)).foregroundStyle(Theme.accent).frame(width: 16, height: 14).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Send to dev").accessibilityLabel("Send to dev")
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if shown.contains(.priority), task.priority != .none {
                    Image(systemName: "flag.fill").font(.system(size: 10)).foregroundStyle(Self.color(task.priority))
                        .help(task.priority.title).accessibilityLabel(task.priority.title)
                }
                Text(task.title).font(.system(size: 13)).foregroundStyle(task.status == .canceled ? Theme.secondary : Theme.primary)
                    .strikethrough(task.status == .canceled).frame(maxWidth: .infinity, alignment: .leading)
            }
            if shown.contains(.description), let detail = task.detail, !task.isPlanStep {  // every step of a plan would preview the same lines
                Text(TaskText.markdown(TaskText.preview(detail))).font(.system(size: 12)).foregroundStyle(Theme.terminalText).lineLimit(3)
            }
            HStack(spacing: 5) {
                Image(systemName: sourceMark).font(.system(size: 9)).foregroundStyle(Theme.secondary)
                    .help(task.source + (task.assignee.map { " · " + TaskItem.assigneeTitle($0) } ?? ""))
                    .accessibilityLabel(task.source)
                CycleMark(id: task.cycle)
                if shown.contains(.assignee), let a = task.assignee { mark("person.crop.circle", TaskItem.assigneeTitle(a), help: "Assignee") }
                if shown.contains(.subtasks), let progress { mark("checklist", "\(progress.done)/\(progress.total)", help: "Sub-tasks done") }
                if shown.contains(.dueDate), let due { mark("calendar", due.text, help: due.overdue ? "Overdue" : "Due", tint: due.overdue ? Theme.error : Theme.secondary) }
                if shown.contains(.estimate), let e = task.estimate { mark("circle.dotted", "\(e)", help: "\(e) point\(e == 1 ? "" : "s")") }
                ForEach(shown.contains(.labels) ? Array(task.labels.prefix(3)) : [], id: \.self) { label in
                    Text(label).font(.system(size: 10)).foregroundStyle(Theme.secondary).lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 1.5)
                        .background(Theme.selected, in: Capsule())
                }
                if shown.contains(.labels), task.labels.count > 3 { Text("+\(task.labels.count - 3)").font(.system(size: 10)).foregroundStyle(Theme.secondary) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Theme.accent : focused ? Theme.focus : Theme.line, lineWidth: selected || focused ? 1.5 : 1))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }

    private func mark(_ icon: String, _ text: String, help: String, tint: Color = Theme.secondary) -> some View {
        HStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 9))
            Text(text).font(.system(size: 10)).lineLimit(1)
        }
        .foregroundStyle(tint).help(help).accessibilityElement(children: .combine).accessibilityLabel("\(help): \(text)")
    }
}
