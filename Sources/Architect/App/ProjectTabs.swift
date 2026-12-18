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

    /// The tab the `general.startupTab` setting names, nil for "last" (keep the tab that was open).
    static func startup(_ setting: String) -> Self? { allCases.first { $0.description == setting } }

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

/// The project's tabs, in the owner's order and without the hidden ones, named where there is room; the rest in a menu
/// at the end, which also holds the hidden ones. Each tab's menu moves or hides it. The selection slides to the tab
/// picked. See `TabBar` for the rules.
struct ProjectTabs: View {
    @Binding var tab: ProjectTab
    let project: UUID
    @State private var width: CGFloat = 0
    @Namespace private var pill
    private var prefs: Preferences { .shared }

    var body: some View {
        let current = TabEntry.shown(tab, in: project)
        let entries = TabEntry.tabs(of: project)
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let all = TabBar.ordered(entries.map(\.id), order: prefs[.generalTabOrder])
        let hidden = Set(prefs[.generalHiddenTabs])
        let inBar = all.filter { !hidden.contains($0) || $0 == current.id }
        let fit = TabBar.fit(inBar, current: current.id, width: width, mode: prefs[.appearanceTabLabels], menuWidth: Height.small + 1) { id in
            let icon = Space.m * 2 + Theme.points(.caption) * 1.5
            let name = byID[id].map { ($0.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: Theme.points(.body), weight: .medium)]).width } ?? 0
            return (icon + 1, icon + Space.xs + name.rounded(.up) + 1)
        }
        HStack(spacing: 1) {
            ForEach(fit.shown.compactMap { byID[$0] }) { t in
                button(t, on: t.id == current.id, named: fit.labeled.contains(t.id), shown: fit.shown, all: all)
            }
            let more = fit.overflow.compactMap { byID[$0] }, away = all.filter { hidden.contains($0) && $0 != current.id }.compactMap { byID[$0] }
            if !more.isEmpty || !away.isEmpty { overflow(more, hidden: away) }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .background(GeometryReader { g in
            Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w }
        })
        .animation(Motion.slow, value: current.id)
        .animation(Motion.slow, value: fit)
    }

    private func button(_ t: TabEntry, on: Bool, named: Bool, shown: [String], all: [String]) -> some View {
        Button { tab = t.tab } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: t.icon).font(.ui(.caption))
                if named { Text(t.title).font(.ui(.body, .medium)).fixedSize() }
            }
            .foregroundStyle(on ? Theme.primary : Theme.secondary)
            .padding(.horizontal, Space.m).frame(height: Height.control)
            .background {
                if on { RoundedRectangle(cornerRadius: Radius.m).fill(Theme.selected).matchedGeometryEffect(id: "selected", in: pill) }
            }
        }
        .buttonStyle(RowStyle())
        .help(t.title + (shortcut(t).map { " (\($0))" } ?? ""))
        .accessibilityLabel(t.title)
        .accessibilityAddTraits(on ? .isSelected : [])
        .contextMenu {
            Button("Move Left") { prefs.set(.generalTabOrder, TabBar.move(t.id, by: -1, shown: shown, all: all)) }.disabled(shown.first == t.id)
            Button("Move Right") { prefs.set(.generalTabOrder, TabBar.move(t.id, by: 1, shown: shown, all: all)) }.disabled(shown.last == t.id)
            Button("Hide Tab") { hide(t, shown: shown) }.disabled(shown.count < 2)
            Divider()
            names
        }
    }

    /// The tabs that do not fit, and the hidden ones, which open from here and can be put back.
    private func overflow(_ more: [TabEntry], hidden: [TabEntry]) -> some View {
        Menu {
            ForEach(more) { t in Button { tab = t.tab } label: { Label(t.title, systemImage: t.icon) } }
            if !hidden.isEmpty {
                Section("Hidden") {
                    ForEach(hidden) { t in Button { tab = t.tab } label: { Label(t.title, systemImage: t.icon) } }
                    Button("Show All Tabs") { prefs.set(.generalHiddenTabs, nil) }
                }
            }
            Divider()
            names
            if !prefs[.generalTabOrder].isEmpty { Button("Reset Tab Order") { prefs.set(.generalTabOrder, nil) } }
        } label: {
            Image(systemName: "chevron.down").font(.ui(.tiny, .semibold)).frame(width: Height.small, height: Height.control)
        }
        .menuStyle(.button).buttonStyle(IconStyle()).menuIndicator(.hidden).fixedSize()
        .help(more.isEmpty ? "Hidden tabs" : "\(more.count) more tab\(more.count == 1 ? "" : "s")").accessibilityLabel("More tabs")
    }

    private var names: some View {
        Picker("Tab Names", selection: Binding(get: { prefs[.appearanceTabLabels] }, set: { prefs.set(.appearanceTabLabels, $0) })) {
            ForEach(Array(zip(Setting.appearanceTabLabels.options, Setting.appearanceTabLabels.optionTitles)), id: \.0) { Text($1).tag($0) }
        }
    }

    private func hide(_ t: TabEntry, shown: [String]) {
        prefs.set(.generalHiddenTabs, prefs[.generalHiddenTabs].filter { $0 != t.id } + [t.id])
        if t.tab == tab, let next = shown.first(where: { $0 != t.id }), let e = TabEntry.tabs(of: project).first(where: { $0.id == next }) { tab = e.tab }
    }

    private func shortcut(_ t: TabEntry) -> String? {
        let r = CommandRegistry.shared
        return r.command("tab.\(t.tab)").flatMap(r.shortcut(for:))?.display
    }
}
