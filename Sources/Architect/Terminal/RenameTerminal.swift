import SwiftUI

/// Asks for a terminal's name: from the pane (double-click on its name, its menu, the palette) and from the sidebar.
private struct RenameTerminal: ViewModifier {
    @EnvironmentObject private var terminals: Terminals
    @Binding var id: String?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert("Rename terminal", isPresented: Binding(get: { id != nil }, set: { if !$0 { id = nil } }), presenting: id) { id in
                TextField("Name", text: $name)
                Button("Rename") { terminals.rename(id, to: name) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("Leave it empty to name it after its folder or program again.") }
            .onChange(of: id) {
                guard let id, let s = terminals.sessions.first(where: { $0.id == id }) else { return }
                name = terminals.customName(s) ?? terminals.name(s)
            }
    }
}

extension View {
    func renameTerminal(_ id: Binding<String?>) -> some View { modifier(RenameTerminal(id: id)) }
}
