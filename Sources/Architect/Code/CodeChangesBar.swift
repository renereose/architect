import SwiftUI

/// Above the diff: which file, side by side or inline, the previous and next change, and for the change the cursor is on
/// the buttons for that hunk. Buttons here rather than widgets inside Monaco: they follow the current change, and stay reliable.
struct CodeChangesBar: View {
    @ObservedObject var changes: CodeChangesModel
    let change: Change

    var body: some View {
        let at = changes.at
        VStack(spacing: 0) {
            HStack(spacing: Space.m) {
                Image(systemName: "plusminus").foregroundStyle(Theme.accent)
                Text(change.path).foregroundStyle(Theme.primary).lineLimit(1).truncationMode(.head)
                Text(side).foregroundStyle(Theme.secondary).lineLimit(1)
                Spacer(minLength: 8)
                IconButton("rectangle.split.2x1", "Side by side", on: !changes.inline) { changes.setInline(false) }
                IconButton("rectangle.split.1x2", "Inline", on: changes.inline) { changes.setInline(true) }
                IconButton("chevron.up", "Previous change (\u{21E7}F7)") { changes.step(-1) }.disabled(at.total == 0)
                IconButton("chevron.down", "Next change (F7)") { changes.step(1) }.disabled(at.total == 0)
                Button("Open in editor") { changes.openInEditor() }.disabled(change.letter == "D")
                IconButton("xmark", "Close the diff") { changes.leave() }
            }
            .padding(.horizontal, Space.l).padding(.vertical, Space.xs)
            let actions = changes.hunkActions
            if !actions.isEmpty || at.total > 0 {
                HStack(spacing: Space.m) {
                    Text(at.total == 0 ? "" : "Change \(at.index + 1) of \(at.total)").foregroundStyle(Theme.secondary)
                    Spacer(minLength: 8)
                    if actions.contains(.stage) { Button("Stage this hunk") { changes.hunk(.stage) } }
                    if actions.contains(.unstage) { Button("Unstage this hunk") { changes.hunk(.unstage) } }
                    if actions.contains(.revert) { Button("Revert this hunk\u{2026}") { revertHunk() } }
                }
                .padding(.horizontal, Space.l).padding(.bottom, Space.xs).disabled(changes.busy)
            }
        }
        .font(.ui(.body))
        .background(Theme.card)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private var side: String {
        switch change.group {
        case .staged: "HEAD on the left, staged on the right"
        case .unstaged: "staged on the left, your file on the right"
        case .untracked: "new file"
        case .branch: "branch point on the left, your file on the right"
        }
    }

    private func revertHunk() {
        let alert = NSAlert()
        alert.messageText = "Revert this change in \u{201C}\(change.path)\u{201D}?"
        alert.informativeText = "The lines go back to what is staged. The change is lost."
        alert.addButton(withTitle: "Revert")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { changes.hunk(.revert) }
    }
}
