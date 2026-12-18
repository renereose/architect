import SwiftUI

/// The head of a column, a swimlane or a group in the list: a mark, the name, the count, and + for a new task in it.
struct TaskGroupHeader: View {
    let group: TaskGroup
    let count: Int
    /// Sub-groups and swimlanes sit a step in and are a little quieter.
    var level = 0
    var onNew: (() -> Void)?

    private var mark: (icon: String, tint: Color) {
        switch group.field {
        case .status: ("circle.fill", TaskStatus(rawValue: group.value)?.tint ?? Theme.secondary)
        case .priority: ("flag.fill", TaskCard.color(TaskPriority(rawValue: group.value) ?? .none))
        case .assignee: ("person.crop.circle", Theme.secondary)
        case .label: ("tag", Theme.secondary)
        case .cycle: ("arrow.triangle.2.circlepath", Theme.secondary)
        case .milestone: ("flag.checkered", Theme.secondary)
        case .blocked, .agent: ("circle", Theme.secondary)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: mark.icon).font(.system(size: group.field == .status ? 7 : 10)).foregroundStyle(mark.tint).frame(width: 12)
            Text(group.title).font(.system(size: 12, weight: level == 0 ? .semibold : .medium)).foregroundStyle(Theme.primary).lineLimit(1)
            Text("\(count)").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            Spacer()
            if let onNew {
                Button(action: onNew) {
                    Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.secondary).frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("New task in \(group.title)").accessibilityLabel("New task in \(group.title)")
            }
        }
        .padding(.leading, CGFloat(level) * 14).padding(.horizontal, 4)
    }
}

extension TaskStatus {
    var tint: Color {
        switch self {
        case .inbox: Theme.blue
        case .backlog: Theme.secondary.opacity(0.6)
        case .ready: Theme.secondary
        case .dev: Theme.accent
        case .review: Theme.purple
        case .done: Theme.green
        case .canceled: Theme.secondary.opacity(0.4)
        }
    }
}
