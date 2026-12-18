import SwiftUI

/// Who a task is assigned to: no one, you, or Claude as "Send to dev" will start it (plain, a command, an agent),
/// from what the project, the user and the user's plugins have, or a typed name.
struct TaskAssigneeMenu: View {
    @Binding var assignee: String?
    let root: String
    /// The project's Claude command: another account has its own commands, agents and plugins.
    let claude: String
    @State private var commands: [String] = []
    @State private var agents: [String] = []
    @State private var typing = false
    @State private var typed = ""

    var body: some View {
        Menu {
            pick("No one", nil)
            pick("You", TaskItem.me)
            Divider()
            pick("Claude, no command", "")
            if !commands.isEmpty { Section("Commands") { ForEach(commands, id: \.self) { pick($0, $0) } } }
            if !agents.isEmpty { Section("Agents") { ForEach(agents, id: \.self) { pick($0, $0) } } }
            Divider()
            Button("Other…") { typed = assignee == TaskItem.me ? "" : assignee ?? ""; typing = true }
        } label: {
            Text(TaskItem.assigneeTitle(assignee))
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Assignee")
        .task(id: root + "\n" + claude) {
            let found = await Task.detached { [root, claude] in SendWith.choices(in: root, config: ClaudeCommand.configDir(claude)) }.value
            (commands, agents) = found
        }
        .alert("Assign to", isPresented: $typing) {
            TextField("/command or agent", text: $typed)
            Button("Assign") { if let name = SendWith.clean(typed) { assignee = name } }.disabled(SendWith.clean(typed) == nil)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A slash command such as /work gets the task as its text. Any other name starts Claude as that agent.")
        }
    }

    private func pick(_ title: String, _ value: String?) -> some View {
        Button { assignee = value } label: {
            if assignee == value { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}
