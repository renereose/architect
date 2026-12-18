import SwiftUI

/// Search, the filter chips and "Filter" to add one, then the layout switch and the display options.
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
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                TextField("Search tasks or ids", text: $query).textFieldStyle(.plain).font(.system(size: 12)).focused(searchFocus)
                    .onSubmit(onLeave).onKeyPress(.escape) { onLeave(); return .handled }.accessibilityLabel("Search tasks")
            }
            .padding(.horizontal, 8).frame(width: 200, height: 26)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(searchFocus.wrappedValue ? Theme.accent : Theme.line, lineWidth: 1))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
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
                Text("\(selected) selected").font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize()
            }
            Picker("Layout", selection: $project.board.options.layout) {
                Image(systemName: "list.bullet").help("List").tag(TaskLayout.list)
                Image(systemName: "rectangle.split.3x1").help("Board").tag(TaskLayout.board)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("Show as list or board")
            IconButton("slider.horizontal.3", "Display options", on: display) { display = true }
                .popover(isPresented: $display, arrowEdge: .bottom) { TaskDisplayOptions(options: $project.board.options) }
        }
    }
}
