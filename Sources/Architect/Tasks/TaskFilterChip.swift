import SwiftUI

/// One filter: its field and the values it keeps ("Status: Ready, In dev"); its menu changes them or removes it.
struct TaskFilterChip: View {
    @Binding var project: Project
    let field: TaskField

    var body: some View {
        let values = project.board.filters[field]
        let names = values.map { field.title(of: $0, in: project) }
        let yesNo = field == .blocked || field == .agent
        Menu {
            TaskFilterValues(project: $project, field: field)
            Divider()
            Button("Remove Filter") { project.board.filters[field] = [] }
        } label: {
            Text(yesNo ? names.joined(separator: " or ") : field.title + ": " + (names.count > 2 ? "\(names.count) values" : names.joined(separator: ", ")))
                .font(.ui(.caption))
        }
        .menuStyle(.borderlessButton).fixedSize()
        .padding(.horizontal, Space.m).frame(height: Height.small)
        .background(Theme.selected, in: Capsule())
        .accessibilityLabel("Filter \(field.title): \(names.joined(separator: ", "))")
    }
}
