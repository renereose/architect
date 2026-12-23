import SwiftUI

/// A paired computer in the sidebar, with its projects as this Mac's own.
struct RemoteSection: View {
    @Bindable var computer: RemoteComputer
    @Binding var tab: ProjectTab
    @AppStorage("selectedProject") private var selectedProject = ""
    @State private var removing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            RemoteStatus(computer: computer)
                .padding(.horizontal, Space.m).frame(maxWidth: .infinity, minHeight: Height.control, alignment: .leading)
                .hoverRow(selected: selectedProject == RemoteKey(computer.id).text)
                .keyRow { selectedProject = RemoteKey(computer.id).text }
                .contextMenu {
                    if !computer.limited { Button("Add Project…") { computer.chooseProject() }.disabled(computer.state != .online) }
                    Button("Reconnect") { computer.connect() }.disabled(computer.state == .online)
                    Divider()
                    Button("Remove \(computer.name)…", role: .destructive) { removing = true }
                }
            SidebarProjects(selection: selection, tab: $tab, computer: computer)
                .environmentObject(computer.store).environmentObject(computer.terminals)
                .disabled(computer.state != .online)
        }
        .opacity(computer.state == .online ? 1 : 0.6)
        .confirmRemoval(of: computer, isPresented: $removing)
        .sheet(item: $computer.choosing) { FolderPicker(computer: computer, choice: $0) }
    }

    private var selection: Binding<Project.ID?> {
        Binding(get: { RemoteKey(text: selectedProject).flatMap { $0.computer == computer.id ? $0.uuid : nil } }, set: { id in
            selectedProject = (id.flatMap(computer.key) ?? RemoteKey(computer.id)).text
            if let t = ProjectTab.startup(Preferences.shared[.generalStartupTab]) { tab = t }
        })
    }
}

extension View {
    /// Asks before a computer is no longer paired. Used by the sidebar and by Settings.
    func confirmRemoval(of computer: RemoteComputer, isPresented: Binding<Bool>) -> some View {
        confirmationDialog("Remove \(computer.name)?", isPresented: isPresented) {
            Button("Remove", role: .destructive) { Task { await Remote.shared.remove(computer) } }
        } message: {
            Text("This Mac can't connect to it any more until you pair them again. Its projects and terminals stay as they are.")
        }
    }
}
