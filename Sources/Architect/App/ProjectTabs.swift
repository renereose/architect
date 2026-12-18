import SwiftUI

/// A tab of a project: one of the built-in ones, or a plugin's panel. `rawValue` is what "tab" saves: a built-in
/// tab's title, or "plugin:<plugin>/<panel>". `description` names it in command ids ("tab.overview").
struct ProjectTab: RawRepresentable, Hashable, Identifiable, CustomStringConvertible {
    let rawValue: String
    let description: String

    private init(_ name: String, _ raw: String) { description = name; rawValue = raw }

    static let overview = Self("overview", "Overview"), tasks = Self("tasks", "Tasks"), sessions = Self("sessions", "Sessions")
    static let code = Self("code", "Code"), browser = Self("browser", "Browser"), runs = Self("runs", "Agent runs")
    static let skills = Self("skills", "Skills & agents"), decisions = Self("decisions", "Decisions"), runtime = Self("runtime", "Runtime")
    static let architecture = Self("architecture", "Architecture"), disk = Self("disk", "Disk")
    /// The built-in tabs in their order; the first nine have ⌘1…⌘9 (CommandRegistry.menuBar).
    static let allCases = [overview, tasks, sessions, code, browser, runs, skills, decisions, runtime, architecture, disk]

    /// A plugin's tab, which exists only while its plugin is on.
    static func plugin(_ plugin: String, _ panel: String) -> Self { let raw = "plugin:\(plugin)/\(panel)"; return Self(raw, raw) }

    /// A built-in tab, or any plugin tab: a saved one whose plugin is off or not loaded yet stays saved, and the
    /// project shows its Overview meanwhile.
    init?(rawValue: String) {
        if let t = Self.allCases.first(where: { $0.rawValue == rawValue }) { self = t; return }
        guard rawValue.hasPrefix("plugin:"), rawValue.count < 200 else { return nil }
        self.init(rawValue, rawValue)
    }

    var id: String { rawValue }
}

/// One tab of the bar: its look, and the view it shows.
struct TabEntry: Identifiable {
    let tab: ProjectTab
    let title: String
    let icon: String
    /// Set for a project's plugin: its tab shows in that project only.
    var project: UUID?
    /// Sessions, Code and Browser lay out their own panels; every other tab is one.
    var panelled = true
    let view: @MainActor (Binding<Project>, Binding<ProjectTab>) -> AnyView
    var id: String { tab.rawValue }

    /// The tabs, in order: the built-in ones, then those of the plugins that are on (PluginManager.apply).
    @MainActor static let registry = Mounted<TabEntry>([
        TabEntry(tab: .overview, title: "Overview", icon: "square.grid.2x2") { AnyView(OverviewView(project: $0, tab: $1)) },
        TabEntry(tab: .tasks, title: "Tasks", icon: "checklist") { p, _ in AnyView(TasksView(project: p)) },
        TabEntry(tab: .sessions, title: "Sessions", icon: "terminal", panelled: false) { p, _ in AnyView(SessionsView(project: p.wrappedValue)) },
        TabEntry(tab: .code, title: "Code", icon: "chevron.left.forwardslash.chevron.right", panelled: false) { p, _ in AnyView(CodeView(project: p.wrappedValue)) },
        TabEntry(tab: .browser, title: "Browser", icon: "globe", panelled: false) { p, _ in AnyView(BrowserView(project: p)) },
        TabEntry(tab: .runs, title: "Agent runs", icon: "point.3.connected.trianglepath.dotted") { p, _ in AnyView(RunsView(project: p.wrappedValue)) },
        TabEntry(tab: .skills, title: "Skills & agents", icon: "wand.and.stars") { p, _ in AnyView(SkillsView(project: p.wrappedValue)) },
        TabEntry(tab: .decisions, title: "Decisions", icon: "signpost.right") { p, _ in AnyView(DecisionsView(project: p)) },
        TabEntry(tab: .runtime, title: "Runtime", icon: "bolt.horizontal") { AnyView(RuntimeView(project: $0.wrappedValue, tab: $1)) },
        TabEntry(tab: .architecture, title: "Architecture", icon: "square.stack.3d.up") { AnyView(ArchitectureView(project: $0.wrappedValue, tab: $1)) },
        TabEntry(tab: .disk, title: "Disk", icon: "internaldrive") { p, _ in AnyView(DiskView(project: p.wrappedValue)) },
    ])

    /// The tabs of a project, and the one to show for `tab`: the Overview while a saved plugin tab is not there.
    @MainActor static func tabs(of project: UUID) -> [TabEntry] { registry.all.filter { $0.project == nil || $0.project == project } }
    @MainActor static func shown(_ tab: ProjectTab, in project: UUID) -> TabEntry {
        tabs(of: project).first { $0.tab == tab } ?? registry.all[0]
    }
}

/// The project's tabs, as icons. The current one also shows its name.
struct ProjectTabs: View {
    @Binding var tab: ProjectTab
    let project: UUID

    var body: some View {
        let shown = TabEntry.shown(tab, in: project).tab
        HStack(spacing: 1) {
            ForEach(Array(TabEntry.tabs(of: project).enumerated()), id: \.element.id) { i, t in
                Button { tab = t.tab } label: {
                    HStack(spacing: 5) {
                        Image(systemName: t.icon).font(.system(size: 11))
                        if shown == t.tab { Text(t.title).font(.system(size: 12, weight: .medium)).fixedSize() }
                    }
                    .foregroundStyle(shown == t.tab ? Theme.primary : Theme.secondary)
                    .padding(.horizontal, 8).frame(height: 26)
                    .hoverRow(selected: shown == t.tab)
                }
                .buttonStyle(.plain)
                .help(t.title + (i < 9 ? " (⌘\(i + 1))" : ""))
                .accessibilityLabel(t.title)
            }
        }
    }
}
