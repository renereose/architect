import SwiftUI

/// The views above the board: Linear's standard ones, then the project's own. Picking one sets the filters (and for
/// a saved view its display options too); a change that differs from the view picked can be saved.
struct TaskViewTabs: View {
    @Binding var project: Project
    /// Asking for a name for a new view; the "Save View…" command sets it too.
    @Binding var saving: Bool
    @State private var renaming: UUID?
    @State private var name = ""

    private var views: [SavedTaskView] { SavedTaskView.builtIn + (project.taskViews ?? []) }
    private var picked: SavedTaskView { views.first { $0.id == project.board.view } ?? SavedTaskView.builtIn[0] }

    /// The board differs from the view picked: a built-in view in its filters, a saved one in filters or options.
    private var changed: Bool {
        let b = project.board
        return b.filters != picked.filters || (!picked.isBuiltIn && b.options != picked.options)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.xxs) {
                ForEach(views) { v in
                    let on = v.id == picked.id
                    Button { pick(v) } label: {
                        Text(v.name).font(.ui(.body, on ? .semibold : .regular))
                            .foregroundStyle(on ? Theme.primary : Theme.secondary).lineLimit(1)
                            .padding(.horizontal, Space.m).frame(height: Height.small)
                            .background(on ? Theme.selected : .clear, in: RoundedRectangle(cornerRadius: Radius.m))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TileStyle()).accessibilityAddTraits(on ? .isSelected : [])
                    .contextMenu {
                        if !v.isBuiltIn {
                            Button("Rename…") { name = v.name; renaming = v.id }
                            Button("Delete View", role: .destructive) { remove(v.id) }
                        }
                    }
                }
                if !changed {
                    IconButton("plus", "Save what the board shows as a new view…") { saving = true }
                } else {
                    if picked.isBuiltIn {
                        Button("Save View…") { saving = true }.buttonStyle(LinkStyle(tint: Theme.accent)).font(.ui(.body)).padding(.leading, Space.s)
                    } else {
                        Menu("Save") {
                            Button("Save Changes to \u{201C}\(picked.name)\u{201D}") { update(picked.id) }
                            Button("Save as New View…") { saving = true }
                            Button("Discard Changes") { pick(picked) }
                        }
                        .menuStyle(.borderlessButton).fixedSize().padding(.leading, Space.s)
                    }
                }
            }
        }
        .alert("Save view", isPresented: Binding(get: { saving || renaming != nil }, set: { if !$0 { saving = false; renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Save") { commitName() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(renaming == nil ? "Keeps the filters, grouping and display options shown now, as a tab above the board." : "A new name for this view.")
        }
        .onChange(of: saving) { _, now in if now { name = "" } }
    }

    /// Each change is written at once: every write of the project saves the file.
    private func pick(_ v: SavedTaskView) {
        var b = project.board
        b.view = v.id
        b.filters = v.filters
        if !v.isBuiltIn { b.options = v.options }
        project.board = b
    }

    private func update(_ id: UUID) {
        guard var list = project.taskViews, let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].filters = project.board.filters
        list[i].options = project.board.options
        project.taskViews = list
    }

    private func remove(_ id: UUID) {
        project.taskViews?.removeAll { $0.id == id }
        if project.taskViews?.isEmpty == true { project.taskViews = nil }
        if project.board.view == id { project.board.view = nil }
    }

    private func commitName() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        if let id = renaming, let i = project.taskViews?.firstIndex(where: { $0.id == id }) {
            project.taskViews?[i].name = n
        } else {
            var p = project
            let v = SavedTaskView(name: n, filters: p.board.filters, options: p.board.options)
            p.taskViews = (p.taskViews ?? []) + [v]
            p.board.view = v.id
            project = p
        }
    }
}
