import SwiftUI

/// A project of a paired computer, in the same tabs as one of this Mac; or the computer itself while there is none to show.
struct RemoteView: View {
    let computer: RemoteComputer
    /// Its id here; nil when no project is selected.
    let project: UUID?
    @Binding var tab: ProjectTab
    @ObservedObject var store: Store
    @EnvironmentObject private var browser: BrowserModel
    @AppStorage("sidebar") private var sidebar = true

    init(computer: RemoteComputer, project: UUID?, tab: Binding<ProjectTab>) {
        self.computer = computer
        self.project = project
        _tab = tab
        store = computer.store
    }

    var body: some View {
        // Before a tab opens one of its addresses.
        let _ = project.map { browser.resolve[$0] = { [weak computer] in await computer?.address($0) ?? $0 } }
        Group {
            if let id = project, store.projects.contains(where: { $0.id == id }) {
                ProjectView(project: Binding(
                    get: { store.projects.first { $0.id == id } ?? Project(name: "", path: "") },
                    set: { new in if let i = store.projects.firstIndex(where: { $0.id == id }) { store.projects[i] = new } }
                ), tab: $tab)
                .id(id)
                .overlay { if computer.state != .online { words.background(Theme.window.opacity(0.88)) } }  // what is open stays
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: Space.m) {
                        if !sidebar { IconButton("sidebar.left", "Show sidebar (⌘B)") { sidebar = true }.padding(.leading, Theme.trafficLights) }
                        RemoteStatus(computer: computer)
                        Spacer()
                    }
                    .padding(.horizontal, Space.m).frame(height: Theme.barHeight).padding(.bottom, Space.xs)
                    .background(WindowDragArea())
                    words.panel().padding(.trailing, Space.m).padding(.bottom, Space.m).padding(.leading, sidebar ? 0 : 8)
                }
                .buttonStyle(ArchButton())
            }
        }
        .environmentObject(store).environmentObject(computer.terminals)
    }

    private var words: some View {
        VStack(spacing: Space.m) {
            switch computer.state {
            case .online where computer.limited:
                Text(store.projects.isEmpty ? "No project is in the folders \(computer.name) shares with this Mac" : "Pick a project of \(computer.name) in the sidebar").foregroundStyle(Theme.secondary)
                Text("What this Mac may use is set there, in Settings › Remote access.").font(.ui(.caption)).foregroundStyle(Theme.secondary)
            case .online:
                Text(store.projects.isEmpty ? "No projects on \(computer.name) yet" : "Pick a project of \(computer.name) in the sidebar").foregroundStyle(Theme.secondary)
                Button("Add Project…") { computer.chooseProject() }
            case .connecting:
                ProgressView().controlSize(.small)
                Text("Connecting to \(computer.name)…").foregroundStyle(Theme.secondary)
            case .outdated:
                Text("Update Architect on \(computer.name)").font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                Text("The version there is too old to show its projects on this Mac. After the update it connects by itself.").foregroundStyle(Theme.secondary)
                Button("Try Now") { computer.connect() }
            case .offline(let why):
                Text("\(computer.name) can't be reached").font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                Text("Is it on, and are you signed in there? Architect keeps trying.").foregroundStyle(Theme.secondary)
                Text(why).font(.ui(.caption)).foregroundStyle(Theme.secondary)
                Button("Try Now") { computer.connect() }
            }
        }
        .font(.ui(.body)).multilineTextAlignment(.center).padding(Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension RemoteComputer {
    func chooseProject() {
        choosing = FolderChoice(title: "Add a project on \(name)", button: "Add This Folder") { [weak self] in try await self?.add($0) }
    }
}
