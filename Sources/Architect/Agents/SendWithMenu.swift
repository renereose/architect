import SwiftUI

/// Picks how "Send to dev" starts Claude: plain, with a slash command or as an agent. Lists what the project, the
/// user and the user's plugins have, and takes a typed name too.
struct SendWithMenu: View {
    @Binding var selection: String?
    let root: String
    /// The project's Claude command: another account has its own commands, agents and plugins.
    let claude: String
    /// What nil stands for, where nil can be picked: the board's choice, when this is for one task.
    var inherited: String?
    @State private var commands: [String] = []
    @State private var agents: [String] = []
    @State private var typing = false
    @State private var typed = ""

    var body: some View {
        Menu {
            if let inherited {
                pick("Same as the board (\(SendWith.label(inherited)))", nil)
                Divider()
            }
            pick("Claude, no command", "")
            if !commands.isEmpty { Section("Commands") { ForEach(commands, id: \.self) { pick($0, $0) } } }
            if !agents.isEmpty { Section("Agents") { ForEach(agents, id: \.self) { pick($0, $0) } } }
            Divider()
            Button("Other…") { typed = selection ?? ""; typing = true }
        } label: {
            Text(selection.map(SendWith.label) ?? "Same as the board")
        }
        .fixedSize()
        .accessibilityLabel("Send to dev with")
        .task(id: root + "\n" + claude) {
            let found = await Task.detached { [root, claude] in SendWith.choices(in: root, config: ClaudeCommand.configDir(claude)) }.value
            (commands, agents) = found
        }
        .alert("Send to dev with", isPresented: $typing) {
            TextField("/command or agent", text: $typed)
            Button("Use") { if let name = SendWith.clean(typed) { selection = name } }.disabled(SendWith.clean(typed) == nil)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A slash command such as /work gets the task as its text. Any other name starts Claude as that agent.")
        }
    }

    private func pick(_ title: String, _ value: String?) -> some View {
        Button { selection = value } label: {
            if selection == value { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}
