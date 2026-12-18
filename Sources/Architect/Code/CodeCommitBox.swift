import SwiftUI

/// Under the list: the message (first line is the title) and the Commit button. No push, no amend, and never a trailer.
struct CodeCommitBox: View {
    @ObservedObject var changes: CodeChangesModel

    var body: some View {
        let staged = changes.list.staged.count, all = changes.list.fileCount
        VStack(alignment: .leading, spacing: Space.s) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $changes.message).font(.ui(.body)).scrollContentBackground(.hidden)
                    .padding(.horizontal, Space.xs).padding(.vertical, Space.xxs)
                if changes.message.isEmpty {
                    Text("Message: the first line is the title").font(.ui(.body)).foregroundStyle(Theme.secondary)
                        .padding(.horizontal, Space.m).padding(.vertical, Space.s).allowsHitTesting(false)
                }
            }
            .frame(height: 64).background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Theme.line))
            .accessibilityLabel("Commit message")
            if let why = changes.problem {
                ScrollView { Text(why).font(.mono(.caption)).foregroundStyle(Theme.error).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 90)
            }
            Button(staged > 0 ? "Commit \(staged) staged" : all > 0 ? "Commit all \(all)\u{2026}" : "Commit") { changes.commitAsking() }
                .buttonStyle(ArchButton(primary: true))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(all == 0 || changes.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || changes.busy)
                .frame(maxWidth: .infinity)
        }
        .padding(Space.m)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}
