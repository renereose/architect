import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var terminals: Terminals
    @EnvironmentObject private var disk: DiskModel
    @AppStorage("selectedProject") private var selectedProject = ""
    @AppStorage("tab") private var tab: ProjectTab = .tasks
    private var selection: Binding<Project.ID?> {
        Binding(get: { UUID(uuidString: selectedProject) }, set: { selectedProject = $0?.uuidString ?? "" })
    }
    @State private var showingImporter = false
    @State private var showingUnreadable = false
    @Bindable private var preferences = Preferences.shared
    @State private var updates = Updates.shared
    @AppStorage("sidebar") private var sidebar = true
    private var commands: CommandRegistry { .shared }
    @AppStorage("sidebarWidth") private var sidebarWidth = 250.0

    var body: some View {
        HStack(spacing: 0) {
            if sidebar {  // not animated: every step would resize the running terminals
                SidebarView(selection: selection, tab: $tab) { showingImporter = true }.frame(width: sidebarWidth)
                SidebarHandle(width: $sidebarWidth)
            }
            detail
        }
        .overlay(alignment: .top) { UpdateNotice(updates: updates).frame(maxWidth: 560) }
        .overlay {
            if commands.paletteOpen {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { commands.paletteOpen = false }
                    CommandPalette(registry: commands).padding(.top, 80)
                }
                .ignoresSafeArea()
            }
        }
        .ignoresSafeArea(edges: .top)  // content runs up beside the traffic lights
        .background(Theme.window.ignoresSafeArea())
        .task {
            terminals.start(); store.startCapture(); updates.start()
            PluginManager.shared.start(store: store, terminals: terminals)
            if store.isNew { preferences.welcome = true }
            showingUnreadable = store.unreadable != nil  // set here: an alert already on at the first draw never shows
            try? await Task.sleep(for: .seconds(2))
            disk.scan(projects: store.projects)
        }
        .sheet(isPresented: $preferences.welcome) {
            store.save()  // however it was closed, it does not come back by itself
            if !store.projects.contains(where: { $0.id == selection.wrappedValue }), let first = store.projects.first { selection.wrappedValue = first.id }
        } content: { WelcomeView() }
        .alert("Your projects could not be read", isPresented: $showingUnreadable, presenting: store.unreadable) { file in
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            Button("OK", role: .cancel) {}
        } message: { file in
            Text("The file may be damaged, or written by a newer version of Architect. Nothing was deleted: it is kept as \(file.lastPathComponent), and Architect starts with an empty list.")
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                selectedProject = store.addProject(at: url).uuidString
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let id = UUID(uuidString: selectedProject), store.projects.contains(where: { $0.id == id }) {
            // Looked up by id on every read, so a removed project can never be indexed out of range.
            ProjectView(project: Binding(
                get: { store.projects.first { $0.id == id } ?? Project(name: "", path: "") },
                set: { new in if let i = store.projects.firstIndex(where: { $0.id == id }) { store.projects[i] = new } }
            ), tab: $tab)
            .id(id)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "folder").font(.system(size: 28))
                Text("No project selected").font(.headline)
                Text("Add a project folder to get started.")
                HStack {
                    if !sidebar { Button("Show sidebar") { sidebar = true } }
                    Button("Add project folder") { showingImporter = true }.buttonStyle(ArchButton(primary: true))
                }
                .buttonStyle(ArchButton()).padding(.top, 8)
            }
            .foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(WindowDragArea())
        }
    }
}
