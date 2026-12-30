import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var terminals: Terminals
    @EnvironmentObject private var disk: DiskModel
    @EnvironmentObject private var browser: BrowserModel
    @Bindable private var remote = Remote.shared
    @AppStorage("selectedProject") private var selectedProject = ""
    @AppStorage("tab") private var tab: ProjectTab = .tasks
    private var selection: Binding<Project.ID?> {
        // Picking a project in the sidebar opens it on the tab the owner chose, if they chose one.
        Binding(get: { UUID(uuidString: selectedProject) }, set: {
            selectedProject = $0?.uuidString ?? ""
            if let t = ProjectTab.startup(preferences[.generalStartupTab]) { tab = t }
        })
    }
    @State private var showingImporter = false
    @State private var adding: NewProjects?
    @State private var showingUnreadable = false
    @Bindable private var preferences = Preferences.shared
    @State private var updates = Updates.shared
    @Bindable private var whatsNew = WhatsNew.shared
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
        .overlay(alignment: .top) {
            VStack(spacing: 0) { UpdateNotice(updates: updates); OutdatedDaemonNotice() }.frame(maxWidth: 560)
        }
        .overlay(alignment: .bottom) { ToastView() }
        .overlay {
            if commands.paletteOpen {
                ZStack(alignment: .top) {
                    Theme.scrim.contentShape(Rectangle()).onTapGesture { commands.paletteOpen = false }
                    CommandPalette(registry: commands).padding(.top, Space.xxxl)
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
                .ignoresSafeArea()
                .transition(.opacity)
            }
        }
        .animation(Motion.fast, value: commands.paletteOpen)
        .ignoresSafeArea(edges: .top)  // content runs up beside the traffic lights
        .background(Theme.window.ignoresSafeArea())
        .task {
            terminals.store = store
            terminals.start(); store.startCapture(); updates.start()
            PluginManager.shared.start(store: store, terminals: terminals)
            remote.start(browser: browser)
            if store.isNew { preferences.welcome = true }
            whatsNew.start(isNew: store.isNew)
            if let t = ProjectTab.startup(preferences[.generalStartupTab]) { tab = t }
            showingUnreadable = store.unreadable != nil  // set here: an alert already on at the first draw never shows
            try? await Task.sleep(for: .seconds(2))
            disk.scan(projects: store.projects)
            disk.scanMachine(projects: store.projects)
            while !Task.isCancelled {  // ponytail: a 10-minute loop, not a volume watcher
                disk.checkSpace()
                try? await Task.sleep(for: .seconds(600))
            }
        }
        .sheet(isPresented: $preferences.welcome) {
            store.save()  // however it was closed, it does not come back by itself
            if !store.projects.contains(where: { $0.id == selection.wrappedValue }), let first = store.projects.first { selection.wrappedValue = first.id }
        } content: { WelcomeView() }
        .sheet(isPresented: $remote.pairing) { PairView() }
        .onChange(of: selectedProject) { remote.computers.forEach { $0.show() } }
        .sheet(isPresented: $whatsNew.showing) { WhatsNewView(whatsNew: whatsNew) }
        .alert("Your projects could not be read", isPresented: $showingUnreadable, presenting: store.unreadable) { file in
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            Button("OK", role: .cancel) {}
        } message: { file in
            Text("The file may be damaged, or written by a newer version of Architect. Nothing was deleted: it is kept as \(file.lastPathComponent), and Architect starts with an empty list.")
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                adding = NewProjects([url], in: store)
                if adding == nil, let known = store.projects.first(where: { $0.path == url.path }) { selectedProject = known.id.uuidString }
            }
        }
        .sheet(item: $adding) { AddProjectView(new: $0) { if let id = $0.first { selectedProject = id.uuidString } } }
    }

    @ViewBuilder private var detail: some View {
        if let id = UUID(uuidString: selectedProject), store.projects.contains(where: { $0.id == id }) {
            // Looked up by id on every read, so a removed project can never be indexed out of range.
            ProjectView(project: Binding(
                get: { store.projects.first { $0.id == id } ?? Project(name: "", path: "") },
                set: { new in if let i = store.projects.firstIndex(where: { $0.id == id }) { store.projects[i] = new } }
            ), tab: $tab)
            .id(id)
        } else if let key = RemoteKey(text: selectedProject), let computer = remote.computers.first(where: { $0.id == key.computer }) {
            RemoteView(computer: computer, project: key.project.isEmpty ? nil : key.uuid, tab: $tab).id(computer.id)
        } else {
            EmptyState("folder", store.projects.isEmpty ? "No project yet. Add a folder to get started." : "No project selected. Pick one in the sidebar (⌘B shows it).",
                       action: ("Add Project Folder…", { showingImporter = true }))
                .background(WindowDragArea())
        }
    }
}
