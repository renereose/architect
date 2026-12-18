import SwiftUI

/// Search, the filter chips and "Filter" to add one, then how Send to dev starts Claude, the layout switch and the
/// display options.
struct TaskFilterBar: View {
    @Binding var project: Project
    @Binding var query: String
    var searchFocus: FocusState<Bool>.Binding
    let selected: Int
    /// Return or Escape in the search: back to the board, the search kept.
    let onLeave: () -> Void
    @State private var display = false

    var body: some View {
        let filters = project.board.filters
        HStack(spacing: Space.m) {
            HStack(spacing: Space.s) {
                Image(systemName: "magnifyingglass").font(.ui(.caption)).foregroundStyle(Theme.secondary)
                TextField("Search tasks or ids", text: $query).textFieldStyle(.plain).font(.ui(.body)).focused(searchFocus)
                    .onSubmit(onLeave).onKeyPress(.escape) { onLeave(); return .handled }.accessibilityLabel("Search tasks")
            }
            .padding(.horizontal, Space.m).frame(width: 200, height: Height.control)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(searchFocus.wrappedValue ? Theme.accent : Theme.line, lineWidth: 1))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.s) {
                    ForEach(TaskField.allCases.filter { !filters[$0].isEmpty }) { f in TaskFilterChip(project: $project, field: f) }
                    Menu {
                        ForEach(TaskField.allCases) { f in Menu(f.title) { TaskFilterValues(project: $project, field: f) } }
                    } label: { Label("Filter", systemImage: "line.3.horizontal.decrease") }
                        .menuStyle(.borderlessButton).fixedSize().help("Add a filter (F)")
                    if !filters.isEmpty || !query.isEmpty {
                        Button("Clear") { query = ""; project.board.filters = TaskFilters() }.buttonStyle(ArchButton()).help("Clear the search and filters")
                    }
                }
            }
            Spacer(minLength: 0)
            if selected > 0 {
                Text("\(selected) selected").font(.ui(.body)).foregroundStyle(Theme.secondary).fixedSize()
            }
            HStack(spacing: Space.xs) {
                Image(systemName: "paperplane").font(.ui(.caption)).foregroundStyle(Theme.secondary)
                SendWithMenu(selection: Binding(get: { project.sendWith ?? "" }, set: { project.sendWith = ($0 ?? "").isEmpty ? nil : $0 }),
                             root: project.activePath, claude: project.claude)
                    .menuStyle(.button).buttonStyle(LinkStyle()).font(.ui(.body))
            }
            .help("Send to dev starts this")
            Picker("Layout", selection: $project.board.options.layout) {
                Image(systemName: "list.bullet").help("List").accessibilityLabel("List").tag(TaskLayout.list)
                Image(systemName: "rectangle.split.3x1").help("Board").accessibilityLabel("Board").tag(TaskLayout.board)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("Show as list or board")
            IconButton("slider.horizontal.3", "Display options", on: display) { display = true }
                .popover(isPresented: $display, arrowEdge: .bottom) { TaskDisplayOptions(options: $project.board.options) }
        }
    }
}
