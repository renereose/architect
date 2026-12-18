import SwiftUI

/// A list of text values, one per line, with add and remove. Saved when a line is finished or left; empty lines are
/// not saved.
struct ListEditor: View {
    let title: String
    let items: [String]
    let set: ([String]) -> Void
    @State private var rows: [Line] = []
    @FocusState private var focus: UUID?

    private struct Line: Identifiable { let id = UUID(); var text: String }
    private var current: [String] { rows.map(\.text).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array($rows.enumerated()), id: \.element.id) { i, $line in
                HStack(spacing: 2) {
                    TextField("Value", text: $line.text)
                        .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                        .focused($focus, equals: line.id).onSubmit(commit)
                        .accessibilityLabel("\(title), item \(i + 1)")
                    IconButton("minus.circle", "Remove \(line.text.isEmpty ? "this line" : line.text)") {
                        rows.removeAll { $0.id == line.id }
                        commit()
                    }
                }
                .padding(.leading, 9).padding(.trailing, 2).frame(height: 28)
                Rectangle().fill(Theme.line).frame(height: 1)
            }
            Button {
                let line = Line(text: "")
                rows.append(line)
                focus = line.id
            } label: {
                Label("Add", systemImage: "plus").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9).frame(height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Add to \(title)")
        }
        .frame(width: 260)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .onAppear { rows = items.map { Line(text: $0) } }
        .onChange(of: items) { if items != current { rows = items.map { Line(text: $0) } } }
        .onChange(of: focus) { commit() }  // leaving a line saves it
    }

    private func commit() { if current != items { set(current) } }
}
