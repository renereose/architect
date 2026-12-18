import SwiftUI

/// The list: a heading per group, with its sub-groups under it, and a row per task.
struct TaskListView: View {
    let project: Project
    let groups: [TaskGroup]
    let options: TaskViewOptions
    let selection: Set<UUID>
    let cursor: UUID?
    let act: (TaskAction) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.xxs, pinnedViews: [.sectionHeaders]) {
                ForEach(groups) { g in
                    Section {
                        if g.subgroups.isEmpty {
                            rows(g.tasks)
                        } else {
                            ForEach(g.subgroups) { s in
                                TaskGroupHeader(group: s, count: s.tasks.count, level: 1) { act(.new(g, s)) }.padding(.vertical, Space.xs)
                                rows(s.tasks)
                            }
                        }
                    } header: {
                        TaskGroupHeader(group: g, count: g.tasks.count) { act(.new(g, nil)) }
                            .padding(.vertical, Space.s).background(Theme.bg)
                    }
                }
            }
        }
        .overlay { if groups.isEmpty { EmptyState("line.3.horizontal.decrease", "No tasks match the search and filters.") } }
    }

    // ponytail: blocked and progress scan every task for every row, quadratic; fine for hundreds of tasks.
    private func rows(_ tasks: [TaskItem]) -> some View {
        ForEach(tasks) { t in
            TaskRow(task: t, ref: project.ref(t), blocked: project.tasks.isBlocked(t.id), progress: project.tasks.progress(of: t.id),
                    selected: selection.contains(t.id), focused: cursor == t.id, shown: options.shown)
                .modifier(TaskInteractions(task: t, project: project, selection: selection, act: act))
        }
    }
}
