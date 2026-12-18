import SwiftUI

/// One column of the board, or with swimlanes its cell in one lane: the cards, each a drop target, and a line where
/// a dragged card would land.
struct TaskColumn: View {
    let project: Project
    let column: TaskGroup
    let lane: TaskGroup?
    let options: TaskViewOptions
    let selection: Set<UUID>
    let cursor: UUID?
    @Binding var spot: DropSpot?
    @Binding var heights: [UUID: CGFloat]
    let act: (TaskAction) -> Void

    private var key: String { (lane.map { $0.id + "/" } ?? "") + column.id }

    var body: some View {
        let tasks = taskCell(column, lane)
        VStack(alignment: .leading, spacing: Space.m) {
            if lane == nil {
                TaskGroupHeader(group: column, count: tasks.count) { act(.new(column, nil)) }.padding(.bottom, Space.xxs)
                ScrollView(showsIndicators: false) { cards(tasks) }
            } else {
                cards(tasks)
            }
        }
        .padding(Space.m)
        .frame(minHeight: lane == nil ? nil : 56, maxHeight: lane == nil ? .infinity : nil, alignment: .top)
        .background(Theme.window, in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Theme.accent.opacity(0.5), lineWidth: spot?.group == key ? 1 : 0))
        // Over a column's header or gaps a card goes to the end of it.
        .onDrop(of: [.plainText], delegate: TaskDrop(group: key, spot: $spot) { act(.drop($0, column, lane, before: $1)) })
    }

    // ponytail: blocked and progress scan every task for every card, quadratic; fine for hundreds of tasks.
    private func cards(_ tasks: [TaskItem]) -> some View {
        let line = Capsule().fill(Theme.accent).frame(height: 2)
        return VStack(spacing: Space.m) {
            ForEach(Array(tasks.enumerated()), id: \.element.id) { i, task in
                if spot == DropSpot(group: key, before: task.id) { line }
                TaskCard(task: task, ref: project.ref(task), blocked: project.tasks.isBlocked(task.id), progress: project.tasks.progress(of: task.id),
                         selected: selection.contains(task.id), focused: cursor == task.id, shown: options.shown, onSend: { act(.send(task.id)) })
                    .background(GeometryReader { g in Color.clear.onAppear { heights[task.id] = g.size.height }.onChange(of: g.size.height) { _, h in heights[task.id] = h } })
                    .modifier(TaskInteractions(task: task, project: project, selection: selection, act: act))
                    .onDrop(of: [.plainText], delegate: TaskDrop(group: key, card: task.id, next: i + 1 < tasks.count ? tasks[i + 1].id : nil,
                                                                 height: heights[task.id] ?? 60, spot: $spot) { act(.drop($0, column, lane, before: $1)) })
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            if spot == DropSpot(group: key, before: nil) { line }
        }
        .animation(Motion.slow, value: tasks.map(\.id))
    }
}
