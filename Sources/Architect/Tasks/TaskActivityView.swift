import SwiftUI

/// A task's history, oldest first, with comments as text, and a field to add one.
struct TaskActivityView: View {
    let activity: [TaskActivity]
    let onComment: (String) -> Void
    @State private var comment = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Activity").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
            ForEach(Array(activity.enumerated()), id: \.offset) { _, a in
                if let text = a.comment {
                    VStack(alignment: .leading, spacing: 4) {
                        line(a, "commented")
                        Text(TaskText.markdown(text)).font(.system(size: 13)).foregroundStyle(Theme.terminalText).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line, lineWidth: 1))
                } else {
                    line(a, a.what)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Leave a comment…", text: $comment, axis: .vertical).lineLimit(1...8)
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .padding(8).background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line, lineWidth: 1))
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
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(a.who).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.primary)
            Text(what).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(2)
            Spacer(minLength: 8)
            Text(a.date.formatted(.relative(presentation: .named))).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                .help(a.date.formatted(date: .abbreviated, time: .shortened))
        }
    }
}
