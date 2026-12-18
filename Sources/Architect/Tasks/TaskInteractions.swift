import SwiftUI

/// What a card and a row share: click (⌘ and ⇧ select), drag (the whole selection when the task is in it), and the
/// context menu.
struct TaskInteractions: ViewModifier {
    @EnvironmentObject private var terminals: Terminals
    let task: TaskItem
    let project: Project
    let selection: Set<UUID>
    var draggable = true
    let act: (TaskAction) -> Void

    func body(content: Content) -> some View {
        content
            .onTapGesture { act(.click(task.id)) }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { act(.open(task.id)) }
            .onDrag {
                // ids as text, so text from elsewhere matches no task
                let ids = selection.contains(task.id) ? selection : [task.id]
                return NSItemProvider(object: project.tasks.map(\.id).filter(ids.contains).map(\.uuidString).joined(separator: ",") as NSString)
            }
            .contextMenu {
                Button("Open") { act(.open(task.id)) }
                if task.status == .inbox {
                    Button("Accept into Backlog") { act(.accept(task.id, .backlog)) }
                    Button("Accept into Ready") { act(.accept(task.id, .ready)) }
                    Button("Decline") { act(.decline(task.id)) }
                }
                if project.tasks.sendCheck(task.id) != .notOpen { Button("Send to dev") { act(.send(task.id)) } }
                if task.status == .dev || task.status == .review, task.session != nil, let c = project.session(for: task.id) {
                    Button(terminals.isOpen(c) ? "Show Terminal" : "Resume Claude Session") { act(.session(task.id)) }
                }
                Divider()
                Menu("Move to") {
                    ForEach(TaskStatus.allCases) { status in Button(status.title) { act(.move(task.id, status)) } }
                }
                Button("Priority…") { act(.menu(task.id, .priority)) }
                Button("Labels…") { act(.menu(task.id, .labels)) }
                Button("Assign…") { act(.menu(task.id, .assignee)) }
                Button("Estimate…") { act(.menu(task.id, .estimate)) }
                Button("Due Date…") { act(.menu(task.id, .dueDate)) }
                Divider()
                Button("Delete…", role: .destructive) { act(.delete(task.id)) }
            }
    }
}
