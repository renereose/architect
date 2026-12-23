import SwiftUI

/// A paired computer in the sidebar, with its projects.
struct RemoteSection: View {
    let computer: RemoteComputer
    @AppStorage("selectedProject") private var selectedProject = ""
    @State private var removing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            RemoteStatus(computer: computer)
                .padding(.horizontal, Space.m).frame(maxWidth: .infinity, minHeight: Height.control, alignment: .leading)
                .hoverRow(selected: selectedProject == RemoteKey(computer.id).text)
                .keyRow { selectedProject = RemoteKey(computer.id).text }
                .contextMenu {
                    Button("Add Project…") { computer.addProject() }.disabled(computer.state != .online)
                    Button("Reconnect") { computer.connect() }.disabled(computer.state == .online)
                    Divider()
                    Button("Remove \(computer.name)…", role: .destructive) { removing = true }
                }
            ForEach(computer.projects) { row($0) }
        }
        .opacity(computer.state == .online ? 1 : 0.6)
        .confirmRemoval(of: computer, isPresented: $removing)
    }

    private func row(_ p: RemoteProject) -> some View {
        let key = RemoteKey(computer.id, p.id).text, current = selectedProject == key
        return HStack(spacing: Space.s) {
            Text(p.name).font(.ui(.body, .semibold)).foregroundStyle(current ? Theme.primary : Theme.secondary)
            if let work = p.work { WorkStatusMark(mark: work) }
            Spacer(minLength: 0)
            if p.open > 0 { Text("\(p.open)").font(.ui(.caption, .semibold)).foregroundStyle(Theme.accent).help("\(p.open) open tasks") }
        }
        .lineLimit(1).padding(.leading, Space.xl).padding(.trailing, Space.m).frame(height: Height.control)
        .hoverRow(selected: current)
        .keyRow { selectedProject = key }
        .help(p.path)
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
