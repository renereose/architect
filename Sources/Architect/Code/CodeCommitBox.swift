import SwiftUI

/// Under the list: the message (first line is the title) and the Commit button. No push, no amend, and never a trailer.
struct CodeCommitBox: View {
    @ObservedObject var changes: CodeChangesModel

    var body: some View {
        let staged = changes.list.staged.count, all = changes.list.fileCount
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $changes.message).font(.system(size: 12.5)).scrollContentBackground(.hidden)
                    .padding(.horizontal, 4).padding(.vertical, 2)
                if changes.message.isEmpty {
                    Text("Message: the first line is the title").font(.system(size: 12.5)).foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 9).padding(.vertical, 6).allowsHitTesting(false)
                }
            }
            .frame(height: 64).background(Theme.inset, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line))
            .accessibilityLabel("Commit message")
            if let why = changes.problem {
                ScrollView { Text(why).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.error).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 90)
            }
            Button(staged > 0 ? "Commit \(staged) staged" : all > 0 ? "Commit all \(all)\u{2026}" : "Commit") { commit() }
                .buttonStyle(ArchButton(primary: true))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(all == 0 || changes.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || changes.busy)
                .frame(maxWidth: .infinity)
        }
        .padding(8)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func commit() {
        changes.commit { n in
            let alert = NSAlert()
            alert.messageText = "Commit all \(n) changed \(n == 1 ? "file" : "files")?"
            alert.informativeText = "Nothing is staged, so every change and every new file is staged first."
            alert.addButton(withTitle: "Commit All")
            alert.addButton(withTitle: "Cancel")
            return alert.runModal() == .alertFirstButtonReturn
        }
    }
}
