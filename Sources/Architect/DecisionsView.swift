import SwiftUI

struct DecisionsView: View {
    @Binding var project: Project
    @State private var newTitle = ""
    @State private var deleting: Decision?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("New decision", text: $newTitle)
                    .archField()
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ScrollView {
                LazyVStack(spacing: 10) { ForEach($project.decisions) { card($0) } }
            }
            .overlay { if project.decisions.isEmpty { Text("No decisions yet.").font(.system(size: 13)).foregroundStyle(Theme.secondary) } }
        }
        .confirmationDialog("Delete \u{201C}\(deleting?.title ?? "")\u{201D}?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { d in
            Button("Delete", role: .destructive) { project.decisions.removeAll { $0.id == d.id } }
        } message: { _ in Text("This can't be undone.") }
        .frame(maxWidth: 860)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tint(_ status: DecisionStatus) -> Color {
        switch status { case .proposed: Theme.accent; case .accepted: Theme.green; case .rejected: Theme.error; case .superseded: Theme.secondary }
    }

    private func card(_ decision: Binding<Decision>) -> some View {
        let d = decision.wrappedValue
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(d.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primary)
                Spacer()
                Text(d.status.rawValue.capitalized).font(.system(size: 12)).foregroundStyle(tint(d.status))
            }
            TextField("Why", text: decision.rationale, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.terminalText)
            Text(d.source).font(.system(size: 11)).foregroundStyle(Theme.secondary)
            if d.status == .proposed {
                HStack(spacing: 8) {
                    Button("Accept") { decision.wrappedValue.status = .accepted }.buttonStyle(ArchButton(primary: true))
                    Button("Reject") { decision.wrappedValue.status = .rejected }
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 12).padding(.horizontal, 14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line, lineWidth: 1))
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
