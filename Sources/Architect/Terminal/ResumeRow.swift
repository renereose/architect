import SwiftUI

/// A Claude session whose terminal is gone: its name, and a Resume button that reopens it with `claude --resume`.
struct ResumeRow: View {
    @EnvironmentObject private var terminals: Terminals
    let session: ClaudeSession
    let project: Project
    /// Called after resuming, to bring the Sessions tab of the project forward.
    var onResume: () -> Void = {}
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            PromptTile(title: "claude").opacity(0.45)
            Text(session.name).font(.system(size: 12.5)).foregroundStyle(Theme.secondary).lineLimit(1)
            Spacer(minLength: 0)
            Button("Resume", action: resume).buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(hover ? Theme.primary : Theme.accent)
        }
        .padding(.leading, 10).padding(.trailing, 8).frame(height: 30)
        .contentShape(Rectangle())
        .hoverRow()
        .onHover { hover = $0 }
        .onTapGesture(perform: resume)
        .help("\(session.name)\n\(session.cwd.abbreviatingHome)\nIts terminal closed while Claude ran. Resume opens it again with \(session.command) --resume.")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(session.name), ended")
        .accessibilityAction(named: "Resume", resume)
        .contextMenu {
            Button("Resume", action: resume)
            Button("Copy Session ID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(session.id, forType: .string)
            }
            Divider()
            Button("Forget") { terminals.dismiss(session) }
        }
    }

    private func resume() {
        if terminals.resume(session, in: project) != nil { onResume() }
    }
}
