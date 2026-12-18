import SwiftUI

/// The values of one field as menu items that switch it on or off in the filters.
struct TaskFilterValues: View {
    @Binding var project: Project
    let field: TaskField

    var body: some View {
        let kept = project.board.filters[field]
        ForEach(field.options(in: project), id: \.self) { v in
            Button { project.board.filters.toggle(v, in: field) } label: {
                let title = field.title(of: v, in: project)
                if kept.contains(v) { Label(title, systemImage: "checkmark") } else { Text(title) }
            }
        }
    }
}
