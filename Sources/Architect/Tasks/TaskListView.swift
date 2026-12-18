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
            LazyVStack(alignment: .leading, spacing: 2, pinnedViews: [.sectionHeaders]) {
                ForEach(groups) { g in
                    Section {
                        if g.subgroups.isEmpty {
                            rows(g.tasks)
                        } else {
                            ForEach(g.subgroups) { s in
                                TaskGroupHeader(group: s, count: s.tasks.count, level: 1) { act(.new(g, s)) }.padding(.vertical, 4)
                                rows(s.tasks)
                            }
                        }
                    } header: {
                        TaskGroupHeader(group: g, count: g.tasks.count) { act(.new(g, nil)) }
                            .padding(.vertical, 6).background(Theme.bg)
                    }
                }
                if groups.isEmpty { Text("No tasks match.").font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(8) }
            }
        }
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
