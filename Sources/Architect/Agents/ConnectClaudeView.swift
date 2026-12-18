import SwiftUI

/// The choice to connect projects to Claude Code, and what that changes. Shown in the welcome wizard and in Settings › Agents.
struct ConnectClaudeView: View {
    @EnvironmentObject private var store: Store
    @State private var found = true

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Toggle(isOn: Binding(get: { Preferences.shared.connectClaude }, set: store.connectClaude)) {
                Text("Connect projects to Claude Code").font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
            }
            .toggleStyle(.switch).tint(Theme.accent)
            Text("Claude can then put its plans and follow-ups on the project's board, and propose decisions for you to accept. You get a notification when it finishes or needs you in one of Architect's terminals.")
                .foregroundStyle(Theme.terminalText)
            VStack(alignment: .leading, spacing: Space.s) {
                Text("What this changes in each project:")
                Text("• Hooks in .claude/settings.local.json")
                Text("• An MCP server named \(McpServer.name), registered for that folder only")
                Text("Switching it off, or removing a project, takes both out again. Terminals and the other tabs work either way.").padding(.top, Space.xs)
            }
            .foregroundStyle(Theme.secondary)
            if !found {
                Label("The claude command was not found on this Mac. Install Claude Code to use this and Send to dev.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.accent)
            }
        }
        .font(.ui(.large)).fixedSize(horizontal: false, vertical: true)
        .task { found = await Task.detached { Self.hasClaude() }.value }
    }

    /// Asks a login shell, as the terminals do: an app started from Finder does not have the user's PATH.
    nonisolated private static func hasClaude() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "command -v claude"]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return true }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}
