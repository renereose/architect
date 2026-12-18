import SwiftUI

/// ⌃G: type `line` or `line:column`, Return to go, Escape to close.
struct GoToLineView: View {
    @EnvironmentObject private var code: CodeModel
    @State private var text = ""
    @State private var bad = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            TextField("Go to line  (12 or 12:5)", text: $text)
                .textFieldStyle(.plain).font(.ui(.large)).focused($focused)
                .onSubmit {
                    if code.goTo(text) { close() } else { bad = true }
                }
                .onKeyPress(.escape) { close(); return .handled }
                .onChange(of: text) { bad = false }
            if bad { Text("Type a line number, or line:column.").font(.ui(.caption)).foregroundStyle(Theme.error) }
        }
        .padding(Space.l).frame(width: 320)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(bad ? Theme.error : Theme.focus.opacity(0.6)))
        .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
        .onAppear { focused = true }
    }

    private func close() {
        code.gotoLine = false
        code.editor.focus()
    }
}
