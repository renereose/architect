import SwiftUI

/// Names and values in two columns, as for environment variables. A row without a name is not saved; of two rows with
/// the same name, the lower one wins.
struct MapEditor: View {
    let title: String
    let pairs: [String: String]
    let set: ([String: String]) -> Void
    @State private var rows: [Pair] = []
    @FocusState private var focus: UUID?

    private struct Pair: Identifiable { let id = UUID(); var key: String; var value: String }
    private var current: [String: String] {
        Dictionary(rows.filter { !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }.map { ($0.key, $0.value) }, uniquingKeysWith: { $1 })
    }

    var body: some View {
        VStack(spacing: 0) {
            if !rows.isEmpty {
                HStack(spacing: 0) {
                    Text("Name").frame(width: 112, alignment: .leading)
                    Text("Value")
                    Spacer()
                }
                .font(.ui(.tiny, .semibold)).foregroundStyle(Theme.secondary)
                .padding(.leading, Space.m).frame(height: Height.small)
                Rectangle().fill(Theme.line).frame(height: 1)
            }
            ForEach($rows) { $pair in
                HStack(spacing: Space.s) {
                    TextField("NAME", text: $pair.key).frame(width: 106)
                        .focused($focus, equals: pair.id).onSubmit(commit)
                        .accessibilityLabel("\(title), name")
                    Rectangle().fill(Theme.line).frame(width: 1, height: 16)
                    TextField("value", text: $pair.value)
                        .onSubmit(commit)
                        .accessibilityLabel("\(title), value of \(pair.key)")
                    IconButton("minus.circle", "Remove \(pair.key.isEmpty ? "this row" : pair.key)") {
                        rows.removeAll { $0.id == pair.id }
                        commit()
                    }
                }
                .textFieldStyle(.plain).font(.mono(.body))
                .padding(.leading, Space.m).padding(.trailing, Space.xxs).frame(height: Height.control)
                Rectangle().fill(Theme.line).frame(height: 1)
            }
            Button {
                let pair = Pair(key: "", value: "")
                rows.append(pair)
                focus = pair.id
            } label: {
                Label("Add", systemImage: "plus").font(.ui(.body)).foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.m).frame(height: Height.control).contentShape(Rectangle())
            }
            .buttonStyle(RowStyle()).accessibilityLabel("Add to \(title)")
        }
        .frame(width: 300)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: Radius.m))
        .onAppear(perform: load)
        .onChange(of: pairs) { if pairs != current { load() } }
        .onChange(of: focus) { commit() }
    }

    private func load() { rows = pairs.sorted { $0.key < $1.key }.map { Pair(key: $0.key, value: $0.value) } }
    private func commit() { if current != pairs { set(current) } }
}
