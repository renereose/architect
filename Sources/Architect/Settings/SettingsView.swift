import SwiftUI

private struct SettingsProjectKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// The project folder the Settings window shows values for, nil for the owner's own. Panes read it too.
    var settingsProject: String? {
        get { self[SettingsProjectKey.self] }
        set { self[SettingsProjectKey.self] = newValue }
    }
}

/// The Settings window (⌘,): sections in a sidebar with a search above them, the chosen section on the right, and at
/// the top the scope: the owner's own values, or the project selected in the main window.
struct SettingsView: View {
    @EnvironmentObject private var store: Store
    @AppStorage("selectedProject") private var selectedProject = ""
    @AppStorage("settingsSection") private var selection = "general"
    @State private var query = ""
    @State private var projectScope = false

    private var project: Project? { store.projects.first { $0.id.uuidString == selectedProject } }
    private var scope: String? { projectScope ? project?.path : nil }
    private var sections: [SettingsSection] {
        SettingsSection.all(declared: Preferences.shared.sections, panes: SettingsPanes.shared.all.map(\.section))
    }
    private var current: SettingsSection { sections.first { $0.id == selection } ?? sections[0] }

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(sections: sections, selection: $selection, query: $query, project: scope)
                .frame(width: 220)
            Rectangle().fill(Theme.line).frame(width: 1)
            VStack(spacing: 0) {
                header
                Rectangle().fill(Theme.line).frame(height: 1)
                if query.isEmpty {
                    SettingsSectionView(section: current, project: scope, projectName: project?.name).id(current.id)
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                } else {
                    SettingsSearchResults(query: query, sections: sections, project: scope) { selection = $0; query = "" }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg)
            .overlay(alignment: .bottom) { ToastView() }
        }
        .environment(\.settingsProject, scope)
        .background(Theme.window)
        .ignoresSafeArea(edges: .top)  // the sidebar runs up behind the window buttons
        .frame(minWidth: 780, idealWidth: 960, maxWidth: .infinity, minHeight: 500, idealHeight: 700, maxHeight: .infinity)
        .background(SettingsWindowSetup())
        .animation(Motion.fast, value: current.id)
        .onExitCommand { query = "" }
        .navigationTitle("Settings")
    }

    private var header: some View {
        HStack(spacing: Space.m) {
            if query.isEmpty {
                Image(systemName: current.icon).font(.ui(.title)).foregroundStyle(Theme.secondary)
                Text(current.title).font(.ui(.title, .semibold)).foregroundStyle(Theme.primary)
            } else {
                Text("Search").font(.ui(.title, .semibold)).foregroundStyle(Theme.primary)
            }
            Spacer(minLength: 12)
            if let project {
                Picker("Scope", selection: $projectScope) {
                    Text("User").tag(false)
                    Text("This project").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("User settings apply everywhere. A project's own win over them, saved in its .architect/settings.json.")
                .accessibilityLabel("Scope")
                Label(project.name, systemImage: "folder").font(.ui(.body, .medium))
                    .foregroundStyle(projectScope ? Theme.primary : Theme.secondary).lineLimit(1)
                    .help(project.path)
            }
        }
        .padding(.horizontal, Space.xxl).frame(height: 56)
        .background(WindowDragArea())
    }
}
