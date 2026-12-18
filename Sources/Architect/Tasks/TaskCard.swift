import SwiftUI

/// One card on the board: priority, title, a markdown preview, label chips, and small marks instead of text lines.
struct TaskCard: View {
    let task: TaskItem
    let selected: Bool
    let onSend: () -> Void
    @State private var hover = false

    private var canSend: Bool { task.status == .inbox || task.status == .ready }

    /// A person for the user's own tasks, the Claude asterisk for agents, a globe for the rest.
    private var sourceMark: String {
        if task.source.hasPrefix("Added by") { return "person.fill" }
        return task.source.lowercased().contains("claude") ? "asterisk" : "globe"
    }

    private var priorityColor: Color {
        switch task.priority {
        case .none: Theme.secondary
        case .low: Theme.blue
        case .medium: Theme.yellow
        case .high: Theme.orange
        case .urgent: Theme.error
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if task.priority != .none {
                    Image(systemName: "flag.fill").font(.system(size: 10)).foregroundStyle(priorityColor)
                        .help(task.priority.title).accessibilityLabel(task.priority.title)
                }
                Text(task.title).font(.system(size: 13)).foregroundStyle(Theme.primary).frame(maxWidth: .infinity, alignment: .leading)
                if canSend && (hover || selected) {
                    Button(action: onSend) {
                        Image(systemName: "paperplane.fill").font(.system(size: 10)).foregroundStyle(Theme.accent).frame(width: 18, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Send to dev").accessibilityLabel("Send to dev")
                }
            }
            if let detail = task.detail, !task.isPlanStep {  // every step of a plan would preview the same lines
                Text(TaskText.markdown(TaskText.preview(detail))).font(.system(size: 12)).foregroundStyle(Theme.terminalText).lineLimit(3)
            }
            HStack(spacing: 5) {
                Image(systemName: sourceMark).font(.system(size: 9)).foregroundStyle(Theme.secondary)
                    .help(task.source + (task.sendWith.map { " · " + SendWith.label($0) } ?? ""))
                    .accessibilityLabel(task.source)
                ForEach(task.labels.prefix(3), id: \.self) { label in
                    Text(label).font(.system(size: 10)).foregroundStyle(Theme.secondary).lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 1.5)
                        .background(Theme.selected, in: Capsule())
                }
                if task.labels.count > 3 { Text("+\(task.labels.count - 3)").font(.system(size: 10)).foregroundStyle(Theme.secondary) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 1.5 : 1))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .help(task.detail ?? "")
    }
}
