import SwiftUI

/// The board: a column per group, side by side. With swimlanes, a row per value of the second level, each with its
/// cell of every column, and the whole board scrolls instead of each column.
struct TaskBoardColumns: View {
    let project: Project
    let groups: [TaskGroup]
    let lanes: [TaskGroup]
    let options: TaskViewOptions
    let selection: Set<UUID>
    let cursor: UUID?
    @Binding var spot: DropSpot?
    @Binding var heights: [UUID: CGFloat]
    let act: (TaskAction) -> Void

    var body: some View {
        // Columns share the width; below 190 points each they scroll sideways.
        GeometryReader { g in
            let n = CGFloat(max(groups.count, 1)), width = max(190, (g.size.width - (n - 1) * 10) / n)
            if groups.isEmpty {
                Text("No tasks match.").font(.system(size: 12)).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if lanes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(groups) { column($0, nil).frame(width: width) }
                    }
                }
            } else {
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            ForEach(groups) { c in TaskGroupHeader(group: c, count: c.tasks.count) { act(.new(c, nil)) }.frame(width: width) }
                        }
                        ForEach(lanes) { lane in
                            VStack(alignment: .leading, spacing: 6) {
                                TaskGroupHeader(group: lane, count: lane.tasks.count, level: 1)
                                HStack(alignment: .top, spacing: 10) {
                                    ForEach(groups) { column($0, lane).frame(width: width) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func column(_ c: TaskGroup, _ lane: TaskGroup?) -> some View {
        TaskColumn(project: project, column: c, lane: lane, options: options, selection: selection, cursor: cursor, spot: $spot, heights: $heights, act: act)
    }
}
