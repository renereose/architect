import SwiftUI

/// A task's history, oldest first, with comments as text, and a field to add one.
struct TaskActivityView: View {
    let activity: [TaskActivity]
    let onComment: (String) -> Void
    @State private var comment = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Activity").font(.ui(.body, .semibold)).foregroundStyle(Theme.secondary)
            ForEach(Array(activity.enumerated()), id: \.offset) { _, a in
                if let text = a.comment {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        line(a, "commented")
                        Text(TaskText.markdown(text)).font(.ui(.large)).foregroundStyle(Theme.terminalText).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(Space.m)
                    .background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
                    .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Theme.line, lineWidth: 1))
                } else {
                    line(a, a.what)
                }
            }
            HStack(alignment: .bottom, spacing: Space.m) {
                TextField("Leave a comment…", text: $comment, axis: .vertical).lineLimit(1...8)
                    .textFieldStyle(.plain).font(.ui(.large))
                    .padding(Space.m).background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
                    .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Theme.line, lineWidth: 1))
                    .accessibilityLabel("Comment")
                Button("Comment", action: send).buttonStyle(ArchButton()).keyboardShortcut(.return, modifiers: .command)
                    .disabled(comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).help("Comment (⌘↩)")
            }
        }
    }

    private func send() {
        let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        onComment(text)
        comment = ""
    }

    private func line(_ a: TaskActivity, _ what: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Text(a.who).font(.ui(.body, .medium)).foregroundStyle(Theme.primary)
            Text(what).font(.ui(.body)).foregroundStyle(Theme.secondary).lineLimit(2)
            Spacer(minLength: 8)
            Text(a.date.formatted(.relative(presentation: .named))).font(.ui(.caption)).foregroundStyle(Theme.secondary)
                .help(a.date.formatted(date: .abbreviated, time: .shortened))
        }
    }
}
