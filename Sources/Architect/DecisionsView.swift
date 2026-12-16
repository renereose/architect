import SwiftUI

struct DecisionsView: View {
    @Binding var project: Project
    @State private var newTitle = ""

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
        .frame(maxWidth: 860)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tint(_ status: DecisionStatus) -> Color {
        switch status { case .proposed: Theme.accent; case .accepted: Theme.green; case .superseded: Theme.secondary }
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
                Button("Accept") { decision.wrappedValue.status = .accepted }.buttonStyle(ArchButton(primary: true)).padding(.top, 2)
            }
        }
        .padding(.vertical, 12).padding(.horizontal, 14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line, lineWidth: 1))
        .contextMenu {
            Button("Mark superseded") { decision.wrappedValue.status = .superseded }
            Button("Delete", role: .destructive) { project.decisions.removeAll { $0.id == d.id } }
        }
    }

    private func add() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        project.decisions.append(Decision(title: title, status: .accepted))
        newTitle = ""
    }
}
