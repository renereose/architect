import SwiftUI

/// Where a project's Claude command is typed or picked: the field, the commands found on this Mac, and what is wrong
/// with the text. Used when a project is added and in its settings.
struct ClaudeCommandField: View {
    @Binding var command: String
    var onSubmit: () -> Void = {}
    @EnvironmentObject private var store: Store
    /// The user's own commands for Claude, once the shell has answered.
    @State private var found: [String] = []

    var body: some View {
        let cleaned = ClaudeCommand.clean(command), choices = ClaudeCommand.choices(used: store.projects.map(\.claude), found: found)
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Claude command").font(.ui(.body, .semibold)).foregroundStyle(Theme.secondary)
            TextField(ClaudeCommand.standard, text: $command).archField().onSubmit(onSubmit)
                .accessibilityLabel("Claude command")
            if choices.count > 1 {
                FlowLayout(spacing: Space.s) {
                    ForEach(choices, id: \.self) { c in
                        let on = cleaned == ClaudeCommand.clean(c)
                        Button(c) { command = c }.buttonStyle(ArchButton(primary: on))
                            .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            Text("What Architect runs instead of claude in this project, for example a shell alias such as claude-personal for a second account. Used by Send to dev, Resume, the board connection and the Agent runs tab. Leave empty for claude.")
                .foregroundStyle(Theme.secondary)
            if cleaned == nil {
                Text("Use one command name, without spaces or options.").foregroundStyle(Theme.error)
            }
        }
        .font(.ui(.body)).fixedSize(horizontal: false, vertical: true)
        .task { found = await Task.detached { ClaudeCommand.installed() }.value }
    }
}
