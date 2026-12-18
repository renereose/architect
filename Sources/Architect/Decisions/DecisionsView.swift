import SwiftUI

struct DecisionsView: View {
    @Binding var project: Project
    @State private var newTitle = ""
    @State private var deleting: Decision?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            HStack {
                TextField("New decision", text: $newTitle)
                    .archField()
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ScrollView {
                LazyVStack(spacing: Space.m) { ForEach($project.decisions) { card($0) } }
            }
            .overlay { if project.decisions.isEmpty { EmptyState("signpost.right", "No decisions yet. Write one above, or an agent proposes one.") } }
        }
        .confirmationDialog("Delete \u{201C}\(deleting?.title ?? "")\u{201D}?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { d in
            Button("Delete", role: .destructive) { project.decisions.removeAll { $0.id == d.id } }
        } message: { _ in Text("This can't be undone.") }
        .frame(maxWidth: 860)
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tint(_ status: DecisionStatus) -> Color {
        switch status { case .proposed: Theme.accent; case .accepted: Theme.green; case .rejected: Theme.error; case .superseded: Theme.secondary }
    }

    private func card(_ decision: Binding<Decision>) -> some View {
        let d = decision.wrappedValue
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(d.title).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                Spacer()
                Text(d.status.rawValue.capitalized).font(.ui(.body)).foregroundStyle(tint(d.status))
            }
            TextField("Why", text: decision.rationale, axis: .vertical)
                .textFieldStyle(.plain).font(.ui(.large)).foregroundStyle(Theme.terminalText)
            Text(d.source).font(.ui(.caption)).foregroundStyle(Theme.secondary)
            if d.status == .proposed {
                HStack(spacing: Space.m) {
                    Button("Accept") { decision.wrappedValue.status = .accepted }.buttonStyle(ArchButton(primary: true))
                    Button("Reject") { decision.wrappedValue.status = .rejected }
                }
                .padding(.top, Space.xxs)
            }
        }
        .padding(.vertical, Space.l).padding(.horizontal, Space.l)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Theme.line, lineWidth: 1))
        .contextMenu {
            ForEach(DecisionStatus.allCases.filter { $0 != d.status && $0 != .proposed }, id: \.self) { s in
                Button("Mark \(s.rawValue)") { decision.wrappedValue.status = s }
            }
            Divider()
            Button("Delete…", role: .destructive) { deleting = d }
        }
    }

    private func add() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        project.decisions.append(Decision(title: title, status: .accepted))
        newTitle = ""
    }
}
