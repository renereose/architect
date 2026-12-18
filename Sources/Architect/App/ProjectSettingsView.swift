import SwiftUI

/// The options of one project. Opened from the project's menu in the sidebar.
struct ProjectSettingsView: View {
    let project: Project
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var command: String
    /// Where the saved command keeps Claude Code's data, once the shell has answered.
    @State private var folder: String?

    init(project: Project) {
        self.project = project
        _command = State(initialValue: project.claudeCommand ?? "")
    }

    private var cleaned: String? { ClaudeCommand.clean(command) }

    private func save() {
        guard let cleaned else { return }
        store.setClaudeCommand(project.id, to: cleaned.isEmpty ? nil : cleaned)
        dismiss()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("\(project.name) settings").font(.ui(.title, .semibold)).foregroundStyle(Theme.primary)
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Claude command").font(.ui(.body, .semibold)).foregroundStyle(Theme.secondary)
                TextField(ClaudeCommand.standard, text: $command).archField().onSubmit(save)
                    .accessibilityLabel("Claude command")
                Text("What Architect runs instead of claude in this project, for example a shell alias such as claude-personal for a second account. Used by Send to dev, Resume, the board connection and the Agent runs tab. Leave empty for claude.")
                    .foregroundStyle(Theme.secondary)
                if cleaned == nil {
                    Text("Use one command name, without spaces or options.").foregroundStyle(Theme.error)
                } else if let folder {
                    Text("\(project.claude) keeps its data in \(folder.abbreviatingHome)").foregroundStyle(Theme.terminalText)
                }
            }
            .font(.ui(.body)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.m) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ArchButton()).keyboardShortcut(.cancelAction)
                Button("Save") { save() }.buttonStyle(ArchButton(primary: true)).keyboardShortcut(.defaultAction).disabled(cleaned == nil)
            }
        }
        .padding(Space.xl)
        .frame(width: 460)
        .background(Theme.card)
        .task {
            let claude = project.claude
            folder = await Task.detached { ClaudeCommand.configDir(claude) }.value
        }
    }
}
